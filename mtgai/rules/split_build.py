"""Opt-in split development build of the rules engine.

``MTGAI_RULES_BUILD=split`` compiles the engine as about forty relocatable
objects (main rules, effect programs, combat, movement, targets...) and links
them without link-time optimization. Editing one service's file recompiles
only that object, instead of the whole engine. The default ``combined`` build
optimizes the engine as one unit; training uses it, and final performance
numbers come from it.

The units follow the ``#line "rules/<file>"`` boundaries that
``engine_source.source()`` emits. Each object's cache key covers its source,
the constants it actually uses, compiler options and NVRTC library, so a
body edit invalidates one object and a state-layout change invalidates the
objects that use the changed constants. Objects compile serially in a
CPU-only child process with the same memory limit as the combined build.
Cache: ``$MTGAI_RULES_DEV_CACHE``, or ``rules-split`` under the data root.
"""

import ctypes as C
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import resource
import subprocess
import sys
import tempfile
import time

from mtgai import paths
from mtgai.rules import schema as abi

PROFILE = "rules-split-v1"
CACHE_VARIABLE = "MTGAI_RULES_DEV_CACHE"
TARGET = ("card_colors.cuh", "stack_targets.cuh", "target.cuh")
ENTRY = (
    "entry_policy.cuh",
    "entry_choice.cuh",
    "permanent_entry.cuh",
    "graveyard_entry.cuh",
)
COMBAT = ("combat.cuh", "blocking.cuh", "combat_damage.cuh", "damage_assignment.cuh")


def private_declaration(section, name):
    """Borrow one exact maintained signature for a split-only private import.

    The selected services have no defaults or aggregate signature expressions.
    Existing declarations are read from their API section; new imports and the
    state exports are derived from their sole definition, so there is no second
    maintained contract or change to the combined source/debug layout.
    """
    pattern = rf"(__device__ [^{{;]*?\b{re.escape(name)}\s*\([^;{{}}]*?\))\s*[;{{]"
    matches = list(re.finditer(pattern, section))
    if len(matches) != 1:
        raise ValueError("Expected one private service signature: " + name)
    signature = matches[0][1]
    if "=" in signature:
        raise ValueError(
            "Private service declaration must not repeat defaults: " + name
        )
    return signature + ";\n"


def translation_units(source):
    """Split explicit source-builder boundaries, without parsing CUDA syntax."""
    definitions = abi.cuda_definitions()
    if not source.startswith(definitions):
        raise ValueError("Rules source does not match the current state ABI")
    main = source[len(definitions) :]
    sections = {}
    for name in (
        "state.cuh",
        "common.cuh",
        "readiness_api.cuh",
        "readiness.cuh",
        "characteristics_api.cuh",
        "counter_placement_api.cuh",
        "counter_placement.cuh",
        "characteristics.cuh",
        "life.cuh",
        "combat_api.cuh",
        "source_information_api.cuh",
        "movement_api.cuh",
        "player_rules_api.cuh",
        "player_rules.cuh",
        "policy_cleanup_query.cuh",
        "policy_damage_info.cuh",
        "policy_damage_query.cuh",
        "policy_order_query.cuh",
        "trigger_modes.cuh",
        "policy_look_query.cuh",
        "policy_outside_query.cuh",
        "policy_scalar_query.cuh",
        "policy_type_query.cuh",
        "keyword_choice.cuh",
        "announcement_query_api.cuh",
        "resolution_cast_api.cuh",
        "resolution_payment_api.cuh",
        "resolution_payment_queries.cuh",
        "resolution_nonmana_queries.cuh",
        "resolution_cast_queries.cuh",
        "spell_cost_queries.cuh",
        "spell_cost_route_queries.cuh",
        "spell_cost_emission.cuh",
        "funding_demand.cuh",
        "announcement_query.cuh",
        "spell_declarations.cuh",
        "spell_declaration_profiles.cuh",
        "library_shuffle.cuh",
        "mill.cuh",
        "movement.cuh",
        "zone_duration.cuh",
        "entry_behold_query.cuh",
        "execution_api.cuh",
        "executor_imports.cuh",
        "spell_copy_api.cuh",
        "spell_copy_imports.cuh",
        "spell_copy_snapshots.cuh",
        "spell_copy.cuh",
        "action_state_api.cuh",
        "mana_observation.cuh",
        "entry_api.cuh",
        "token_creation_api.cuh",
        "token_creation_imports.cuh",
        "token_creation.cuh",
        "legend_api.cuh",
        "legend_rule.cuh",
        "information_api.cuh",
        "mana_sources_api.cuh",
        "announcement_api.cuh",
        "activation_costs_api.cuh",
        "command_dispatch_api.cuh",
        "command_dispatch_imports.cuh",
        "command_dispatch.cuh",
        "announcement.cuh",
        "activation_costs.cuh",
        "mana_sources.cuh",
        "information.cuh",
        "library_api.cuh",
        "library_banks.cuh",
        "look_api.cuh",
        "look_imports.cuh",
        "look.cuh",
        "library_reveal.cuh",
        "basic_land_search_api.cuh",
        "basic_land_search.cuh",
        "counter_removal_api.cuh",
        "counter_removal_imports.cuh",
        "counter_removal.cuh",
        "library_exile.cuh",
        "dynamic_modifiers.cuh",
        *ENTRY,
        "target_api.cuh",
        *TARGET,
        "noncombat.cuh",
        "effect_programs.cuh",
        "source_information.cuh",
        "granted_loyalty.cuh",
        *COMBAT,
    ):
        pattern = (
            rf'#line 1 "rules/{re.escape(name)}"\n(.*?)#line (\d+) "rules/engine.cu"'
        )
        found = list(re.finditer(pattern, main, re.S))
        if len(found) != 1:
            raise ValueError("Expected one explicit rules source section: " + name)
        match = found[0]
        sections[name] = f'#line 1 "rules/{name}"\n' + match[1]
        main = (
            main[: match.start()]
            + f'#line {match[2]} "rules/engine.cu"'
            + main[match.end() :]
        )
    main = sections["resolution_payment_api.cuh"] + main
    # A following source directive overrides an engine mapping before any code.
    # Extracting a new include can add such an inert mapping in the middle too;
    # it must not invalidate main or change any executable source line mapping.
    main = re.sub(
        r'#line \d+ "rules/engine\.cu"\n(?=(?:[ \t]*\n)*#line \d+ "[^"\n]+")',
        "",
        main,
    )
    # Extracting an appended service leaves only blank lines / engine mappings
    # after the last real main statement. No instruction follows those mappings;
    # retaining them would recompile main merely because another object was added.
    # Preserve every mapping which still precedes code, including other filenames.
    lines = main.splitlines()
    while lines and (
        not lines[-1].strip()
        or re.fullmatch(r'#line \d+ "rules/engine\.cu"', lines[-1])
    ):
        lines.pop()
    main = "\n".join(lines) + "\n"
    state_api = '#line 1 "rules/generated/state_api.cuh"\n' + "".join(
        private_declaration(sections["state.cuh"], name)
        for name in ("stabilize", "cleanup")
    )
    state_imports = '#line 1 "rules/generated/state_imports.cuh"\n' + "".join(
        private_declaration(sections["command_dispatch_imports.cuh"], name)
        for name in ("advance_boundary", "place_or_order")
    )
    state_imports += "".join(
        private_declaration(main, name)
        for name in (
            "equipment_link_state",
            "refresh_equipment_links",
            "object_ceases_at_sba",
            "remove_known_library_position",
            "expire_land_permissions",
            "expire_exile_play_permissions",
        )
    )
    state_imports += private_declaration(
        sections["token_creation_api.cuh"], "refresh_expired_copy_layers"
    )
    header = (
        "#pragma once\n"
        + definitions
        + sections["common.cuh"]
        + sections["readiness_api.cuh"]
        + sections["characteristics_api.cuh"]
        + sections["counter_placement_api.cuh"]
        + sections["life.cuh"]
        + sections["combat_api.cuh"]
        + sections["source_information_api.cuh"]
        + sections["movement_api.cuh"]
        + sections["player_rules_api.cuh"]
        + sections["execution_api.cuh"]
        + sections["action_state_api.cuh"]
        + sections["entry_api.cuh"]
        + sections["legend_api.cuh"]
        + sections["information_api.cuh"]
        + sections["mana_sources_api.cuh"]
        + sections["announcement_api.cuh"]
        + sections["target_api.cuh"]
    )
    discard_cost_imports = (
        '#line 1 "rules/generated/discard_cost_imports.cuh"\n'
        + "".join(
            private_declaration(sections["activation_costs_api.cuh"], name)
            for name in (
                "validate_selected_discard_cost",
                "commit_selected_discard_cost",
            )
        )
    )
    return {
        "shared.cuh": header,
        "main.cu": '#include "shared.cuh"\n'
        + discard_cost_imports
        + private_declaration(
            sections["entry_choice.cuh"], "pending_effective_aura_entry"
        )
        + "".join(
            private_declaration(sections[section], name)
            for section, name in (
                ("combat.cuh", "attacker_eligibility"),
                ("combat.cuh", "valid_defender"),
                ("combat.cuh", "planeswalker_attack_limits_error"),
                ("blocking.cuh", "blocker_eligibility"),
            )
        )
        + state_api
        + private_declaration(sections["keyword_choice.cuh"], "apply_keyword_choice")
        + sections["command_dispatch_api.cuh"]
        + sections["spell_copy_api.cuh"]
        + sections["token_creation_api.cuh"]
        + sections["library_api.cuh"]
        + sections["look_api.cuh"]
        + sections["counter_removal_api.cuh"]
        + sections["basic_land_search_api.cuh"]
        + main,
        "readiness.cu": '#include "shared.cuh"\n' + sections["readiness.cuh"],
        "state.cu": '#include "shared.cuh"\n'
        + state_api
        + sections["library_api.cuh"]
        + state_imports
        + sections["state.cuh"],
        "token_creation.cu": '#include "shared.cuh"\n'
        + sections["token_creation_api.cuh"]
        + sections["token_creation_imports.cuh"]
        + sections["token_creation.cuh"],
        "command_dispatch.cu": '#include "shared.cuh"\n'
        + sections["command_dispatch_api.cuh"]
        + sections["command_dispatch_imports.cuh"]
        + sections["command_dispatch.cuh"],
        "characteristics.cu": '#include "shared.cuh"\n'
        + sections["characteristics.cuh"],
        "mana_observation.cu": '#include "shared.cuh"\n'
        + sections["mana_observation.cuh"],
        "mana_sources.cu": '#include "shared.cuh"\n' + sections["mana_sources.cuh"],
        "keyword_choice.cu": '#include "shared.cuh"\n'
        + private_declaration(main, "grant_keywords")
        + sections["keyword_choice.cuh"],
        "policy_scalar_query.cu": '#include "shared.cuh"\n'
        + private_declaration(main, "preflight_resolution_scalar_answer")
        + private_declaration(
            sections["counter_removal.cuh"], "preflight_counter_removal_answer"
        )
        + private_declaration(
            sections["counter_placement.cuh"], "preflight_proliferate_answer"
        )
        + "".join(
            private_declaration(sections[section], name)
            for section, name in (
                ("mana_sources.cuh", "preflight_mana_color_answer"),
                ("keyword_choice.cuh", "preflight_keyword_choice"),
                ("keyword_choice.cuh", "source_keyword_context"),
            )
        )
        + private_declaration(main, "hand_card")
        + private_declaration(main, "group_discard_member")
        + "".join(
            private_declaration(main, name)
            for name in (
                "outside_card_member",
                "outside_card_name",
                "outside_pair_available",
            )
        )
        + sections["policy_outside_query.cuh"]
        + sections["policy_scalar_query.cuh"],
        "policy_type_query.cu": '#include "shared.cuh"\n'
        + private_declaration(main, "apply_resolution_answer")
        + sections["policy_type_query.cuh"],
        "information.cu": '#include "shared.cuh"\n' + sections["information.cuh"],
        "look.cu": '#include "shared.cuh"\n'
        + sections["look_api.cuh"]
        + sections["library_api.cuh"]
        + sections["look_imports.cuh"]
        + sections["look.cuh"],
        "library_banks.cu": '#include "shared.cuh"\n'
        + sections["library_api.cuh"]
        + sections["library_banks.cuh"],
        "library_reveal.cu": '#include "shared.cuh"\n'
        + sections["library_api.cuh"]
        + sections["library_reveal.cuh"],
        "counter_removal.cu": '#include "shared.cuh"\n'
        + sections["counter_removal_api.cuh"]
        + sections["counter_removal_imports.cuh"]
        + sections["counter_removal.cuh"],
        "basic_land_search.cu": '#include "shared.cuh"\n'
        + sections["basic_land_search_api.cuh"]
        + sections["library_api.cuh"]
        + sections["basic_land_search.cuh"],
        "mill.cu": '#include "shared.cuh"\n'
        + sections["library_api.cuh"]
        + sections["mill.cuh"],
        "policy_damage_query.cu": '#include "shared.cuh"\n'
        + sections["policy_damage_info.cuh"]
        + "".join(
            private_declaration(sections[section], name)
            for section, name in (
                ("damage_assignment.cuh", "validate_combat_damage_assignment"),
                ("combat_damage.cuh", "decode_pending_assignment_total"),
            )
        )
        + sections["policy_damage_query.cuh"],
        "policy_cleanup_query.cu": '#include "shared.cuh"\n'
        + sections["policy_cleanup_query.cuh"],
        "policy_look_query.cu": '#include "shared.cuh"\n'
        + private_declaration(sections["look.cuh"], "query_look_choice")
        + sections["policy_look_query.cuh"],
        "trigger_modes.cu": '#include "shared.cuh"\n' + sections["trigger_modes.cuh"],
        "policy_order_query.cu": '#include "shared.cuh"\n'
        + private_declaration(main, "valid_order_choice")
        + sections["policy_order_query.cuh"],
        "player_rules.cu": '#include "shared.cuh"\n' + sections["player_rules.cuh"],
        "library_shuffle.cu": '#include "shared.cuh"\n'
        + sections["library_api.cuh"]
        + sections["library_shuffle.cuh"],
        "dynamic_modifiers.cu": '#include "shared.cuh"\n'
        + sections["dynamic_modifiers.cuh"],
        "library_exile.cu": '#include "shared.cuh"\n'
        + sections["library_api.cuh"]
        + sections["library_exile.cuh"],
        "legend.cu": '#include "shared.cuh"\n' + sections["legend_rule.cuh"],
        "entry.cu": '#include "shared.cuh"\n'
        + "\n".join(sections[name] for name in ENTRY),
        "entry_query.cu": '#include "shared.cuh"\n'
        + "".join(
            private_declaration(sections["entry_choice.cuh"], name)
            for name in (
                "pending_effective_aura_entry",
                "pending_entry_behold_definition",
                "validate_behold_witness",
            )
        )
        + sections["entry_behold_query.cuh"],
        "announcement_query.cu": '#include "shared.cuh"\n'
        + discard_cost_imports
        + sections["announcement_query_api.cuh"]
        + sections["spell_cost_queries.cuh"]
        + "".join(
            private_declaration(sections["activation_costs_api.cuh"], name)
            for name in ("validate_activation_tap_cost", "validate_selected_tap_cost")
        )
        + sections["spell_cost_route_queries.cuh"]
        + sections["spell_cost_emission.cuh"]
        + sections["resolution_cast_api.cuh"]
        + sections["funding_demand.cuh"]
        + sections["resolution_payment_api.cuh"]
        + private_declaration(main, "related_stack_index")
        + sections["resolution_payment_queries.cuh"]
        + private_declaration(main, "hand_card")
        + sections["resolution_nonmana_queries.cuh"]
        + sections["announcement_query.cuh"],
        "resolution_cast_queries.cu": '#include "shared.cuh"\n'
        + sections["announcement_query_api.cuh"]
        + sections["resolution_cast_api.cuh"]
        + sections["resolution_cast_queries.cuh"],
        "spell_declarations.cu": '#include "shared.cuh"\n'
        + sections["spell_declaration_profiles.cuh"]
        + sections["announcement_query_api.cuh"]
        + sections["spell_declarations.cuh"],
        "announcement.cu": '#include "shared.cuh"\n'
        + sections["activation_costs_api.cuh"]
        + sections["resolution_cast_api.cuh"]
        + sections["announcement.cuh"],
        "activation_costs.cu": '#include "shared.cuh"\n'
        + sections["activation_costs_api.cuh"]
        + sections["activation_costs.cuh"],
        "noncombat.cu": '#include "shared.cuh"\n' + sections["noncombat.cuh"],
        "execution.cu": '#include "shared.cuh"\n'
        + sections["spell_copy_api.cuh"]
        + sections["executor_imports.cuh"]
        + sections["effect_programs.cuh"],
        "spell_copy.cu": '#include "shared.cuh"\n'
        + sections["spell_copy_api.cuh"]
        + sections["spell_copy_imports.cuh"]
        + sections["spell_copy_snapshots.cuh"]
        + sections["spell_copy.cuh"],
        "source_information.cu": '#include "shared.cuh"\n'
        + sections["source_information.cuh"]
        + sections["granted_loyalty.cuh"],
        "counter_placement.cu": '#include "shared.cuh"\n'
        + sections["counter_placement.cuh"],
        "movement.cu": '#include "shared.cuh"\n'
        + sections["movement.cuh"]
        + sections["zone_duration.cuh"],
        "target.cu": '#include "shared.cuh"\n'
        + "\n".join(sections[name] for name in TARGET),
        "combat.cu": '#include "shared.cuh"\n'
        + "\n".join(sections[name] for name in COMBAT),
    }


def object_header(body, shared):
    """Keep only referenced object-like constants, including value dependencies.

    The canonical header remains complete for evidence/source inspection. Each
    cached compiler input contains the same helper/API bodies and only constants
    its body or those interfaces actually mention. Layout/width dependencies are
    retained wherever used; adding an unrelated numeric profile is not an ABI edit.
    Comments can conservatively retain an extra constant, never remove a use.
    """
    pattern = r"^#define ([A-Za-z_]\w*) ([^\n]*)\n"
    definitions = dict(re.findall(pattern, shared, re.M))
    interface = re.sub(pattern, "", shared, flags=re.M)
    identifiers = set(re.findall(r"\b[A-Za-z_]\w*\b", body + interface))
    pending = list(identifiers & definitions.keys())
    required = set(pending)
    while pending:
        name = pending.pop()
        dependencies = set(re.findall(r"\b[A-Za-z_]\w*\b", definitions[name]))
        new = (dependencies & definitions.keys()) - required
        required.update(new)
        pending.extend(new)
    selected = "".join(
        f"#define {name} {value}\n"
        for name, value in definitions.items()
        if name in required
    )
    return selected + interface


def digest(body):
    return hashlib.sha256(body).hexdigest()


def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":")).encode()


def cache_directory():
    configured = os.environ.get(CACHE_VARIABLE)
    if configured:
        return Path(configured).expanduser().resolve()
    return paths.data_path("rules-split")


def object_key(unit, header, options, compiler):
    return digest(
        canonical(
            dict(
                profile=PROFILE,
                options=options,
                compiler=compiler,
                source=digest(unit.encode()),
                header=digest(header.encode()),
            )
        )
    )


def compile_object(nvrtc, unit, header, options, name):
    """NVRTC one unit to relocatable ELF for the real target."""
    from mtgai.cuda.toolchain import check

    nvrtc.nvrtcCreateProgram.argtypes = [
        C.POINTER(C.c_void_p),
        C.c_char_p,
        C.c_char_p,
        C.c_int,
        C.POINTER(C.c_char_p),
        C.POINTER(C.c_char_p),
    ]
    nvrtc.nvrtcCompileProgram.argtypes = [C.c_void_p, C.c_int, C.POINTER(C.c_char_p)]
    nvrtc.nvrtcDestroyProgram.argtypes = [C.POINTER(C.c_void_p)]
    for suffix in ("ProgramLog", "CUBIN"):
        getattr(nvrtc, "nvrtcGet" + suffix + "Size").argtypes = [
            C.c_void_p,
            C.POINTER(C.c_size_t),
        ]
        getattr(nvrtc, "nvrtcGet" + suffix).argtypes = [C.c_void_p, C.c_void_p]
    program = C.c_void_p()
    headers = (C.c_char_p * 1)(header.encode())
    names = (C.c_char_p * 1)(b"shared.cuh")
    check(
        nvrtc.nvrtcCreateProgram(
            C.byref(program), unit.encode(), name.encode(), 1, headers, names
        ),
        "NVRTC create " + name,
    )
    try:
        encoded = (C.c_char_p * len(options))(*(o.encode() for o in options))
        status = nvrtc.nvrtcCompileProgram(program, len(options), encoded)
        if status:
            size = C.c_size_t()
            nvrtc.nvrtcGetProgramLogSize(program, C.byref(size))
            log = C.create_string_buffer(size.value)
            nvrtc.nvrtcGetProgramLog(program, log)
            raise RuntimeError(
                f"CUDA compile of {name} failed: "
                + log.value.decode(errors="replace")[-4000:]
            )
        size = C.c_size_t()
        check(nvrtc.nvrtcGetCUBINSize(program, C.byref(size)), "ELF size")
        body = C.create_string_buffer(size.value)
        check(nvrtc.nvrtcGetCUBIN(program, body), "ELF")
        if not body.raw.startswith(b"\x7fELF"):
            raise RuntimeError("Expected relocatable ELF from " + name)
        return body.raw
    finally:
        nvrtc.nvrtcDestroyProgram(C.byref(program))


def compile_missing(request_path):
    """Child process: compile every object not yet cached, one at a time."""
    from concurrent.futures import ThreadPoolExecutor

    from mtgai.cuda.worker import MAX_ADDRESS_SPACE, memory_peaks_kib

    soft, hard = resource.getrlimit(resource.RLIMIT_AS)
    resource.setrlimit(resource.RLIMIT_AS, (min(MAX_ADDRESS_SPACE, hard), hard))
    request = json.loads(Path(request_path).read_text())
    nvrtc = C.CDLL(request["library"])
    objects = Path(request["objects"])
    report = {}
    for name, item in request["missing"].items():
        started = time.perf_counter()
        # NVRTC changes the thread locale; keep that in a short-lived thread.
        with ThreadPoolExecutor(max_workers=1) as executor:
            body = executor.submit(
                compile_object,
                nvrtc,
                item["unit"],
                item["header"],
                request["options"],
                name,
            ).result()
        pending = objects / (item["key"] + ".pending")
        pending.write_bytes(body)
        pending.replace(objects / (item["key"] + ".o"))
        report[name] = time.perf_counter() - started
    print(json.dumps(dict(seconds=report, peak_rss_kib=memory_peaks_kib()[1])))


def link(bodies, driver):
    """Link relocatable objects into one CUBIN; no device LTO."""
    from mtgai.cuda.toolchain import check

    driver.cuLinkCreate_v2.argtypes = [
        C.c_uint,
        C.c_void_p,
        C.c_void_p,
        C.POINTER(C.c_void_p),
    ]
    driver.cuLinkAddData_v2.argtypes = [
        C.c_void_p,
        C.c_uint,
        C.c_void_p,
        C.c_size_t,
        C.c_char_p,
        C.c_uint,
        C.c_void_p,
        C.c_void_p,
    ]
    driver.cuLinkComplete.argtypes = [
        C.c_void_p,
        C.POINTER(C.c_void_p),
        C.POINTER(C.c_size_t),
    ]
    driver.cuLinkDestroy.argtypes = [C.c_void_p]
    state = C.c_void_p()
    check(driver.cuLinkCreate_v2(0, None, None, C.byref(state)), "link create")
    buffers = []
    try:
        for name, body in bodies.items():
            buffer = C.create_string_buffer(body)
            buffers.append(buffer)
            cubin_input = 0
            check(
                driver.cuLinkAddData_v2(
                    state, cubin_input, buffer, len(body), name.encode(), 0, None, None
                ),
                "link object " + name,
            )
        pointer, size = C.c_void_p(), C.c_size_t()
        check(driver.cuLinkComplete(state, C.byref(pointer), C.byref(size)), "link")
        return C.string_at(pointer, size.value)
    finally:
        driver.cuLinkDestroy(state)


def image_loader(source, identity):
    """``KernelModule`` hook: build or reuse objects, then link them.

    Prints one line with the objects rebuilt, compile seconds, compiler peak
    RSS and link seconds.
    """
    import torch

    from mtgai.cuda.toolchain import libraries

    nvrtc_library = next(
        Path(torch.__file__).parents[1].glob("nvidia/cuda_nvrtc/lib/libnvrtc.so*")
    )
    _, driver = libraries(torch)
    options = [
        "--gpu-architecture=" + identity["arch"],
        "--std=c++14",
        "--relocatable-device-code=true",
    ]
    compiler = dict(nvrtc=identity["nvrtc"], library=digest(nvrtc_library.read_bytes()))
    cache = cache_directory()
    objects = cache / "objects"
    objects.mkdir(parents=True, exist_ok=True)
    units = translation_units(source)
    shared = units.pop("shared.cuh")
    keys, missing = {}, {}
    for name, unit in units.items():
        header = object_header(unit, shared)
        keys[name] = object_key(unit, header, options, compiler)
        if not (objects / (keys[name] + ".o")).exists():
            missing[name] = dict(unit=unit, header=header, key=keys[name])
    report = dict(seconds={}, peak_rss_kib=0)
    started = time.perf_counter()
    if missing:
        with (cache / "compile.lock").open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            with tempfile.TemporaryDirectory(dir=cache) as work:
                request = Path(work) / "request.json"
                request.write_text(
                    json.dumps(
                        dict(
                            missing=missing,
                            options=options,
                            library=str(nvrtc_library),
                            objects=str(objects),
                        )
                    )
                )
                environment = dict(os.environ, CUDA_VISIBLE_DEVICES="")
                environment["PYTHONPATH"] = os.pathsep.join(
                    part
                    for part in (str(paths.REPOSITORY), environment.get("PYTHONPATH"))
                    if part
                )
                completed = subprocess.run(
                    [sys.executable, "-m", __name__, str(request)],
                    env=environment,
                    capture_output=True,
                    text=True,
                )
                if completed.returncode:
                    raise RuntimeError(
                        "Split compile failed:\n" + completed.stderr[-8000:]
                    )
                report = json.loads(completed.stdout.strip().splitlines()[-1])
    compile_seconds = time.perf_counter() - started
    started = time.perf_counter()
    body = link(
        {n: (objects / (k + ".o")).read_bytes() for n, k in keys.items()}, driver
    )
    link_seconds = time.perf_counter() - started
    print(
        f"rules split build: {len(missing)}/{len(keys)} objects rebuilt in "
        f"{compile_seconds:.1f} s (compiler peak RSS "
        f"{report['peak_rss_kib'] / 1024**2:.2f} GiB), link {link_seconds:.1f} s",
        file=sys.stderr,
    )
    identity = dict(
        identity,
        profile=PROFILE,
        options=options,
        link="cuLinkCreate_v2/relocatable/no-lto",
        objects=keys,
    )
    diagnostics = dict(
        split_objects=len(keys),
        split_rebuilt=sorted(missing),
        split_compile_seconds=compile_seconds,
        split_compiler_peak_rss_kib=report["peak_rss_kib"],
        split_link_seconds=link_seconds,
    )
    return body, not missing, identity, diagnostics


if __name__ == "__main__":
    compile_missing(sys.argv[1])
