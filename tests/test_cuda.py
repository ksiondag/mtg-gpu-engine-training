import json
import struct

import pytest

from mtgai.cuda import cache, toolchain, worker

IDENTITY = dict(arch="sm_00", options=["--std=c++14"])
ELF = b"\x7fELF-not-really"


def test_entrypoints_need_extern_c():
    source = """
    extern "C" __global__ void b(int *x) {}
    extern "C" __global__ __launch_bounds__(128, 2) void a(int *x) {}
    __global__ void hidden(int *x) {}
    """
    assert toolchain.entrypoints(source) == ["a", "b"]


def test_cache_directory_follows_environment(monkeypatch, tmp_path):
    monkeypatch.setenv(cache.CACHE_VARIABLE, str(tmp_path))
    assert cache.directory() == tmp_path.resolve()


def test_cache_builds_once_and_then_hits(tmp_path):
    calls = []

    def build():
        calls.append(1)
        return ELF, {"nvrtc_seconds": 1.5}

    first = cache.cached_cubin("source", IDENTITY, build, cache=tmp_path)
    second = cache.cached_cubin("source", IDENTITY, build, cache=tmp_path)
    assert first == (ELF, False, {"nvrtc_seconds": 1.5})
    assert second == (ELF, True, {"nvrtc_seconds": 1.5})
    assert len(calls) == 1


def test_cache_key_covers_source_and_identity():
    other = dict(IDENTITY, arch="sm_01")
    keys = {
        cache.key("a", IDENTITY),
        cache.key("b", IDENTITY),
        cache.key("a", other),
    }
    assert len(keys) == 3


def test_cache_rebuilds_a_corrupted_entry(tmp_path):
    cache.cached_cubin("source", IDENTITY, lambda: (ELF, {}), cache=tmp_path)
    (entry,) = tmp_path.glob("*.cubin")
    entry.write_bytes(entry.read_bytes()[:-1] + b"!")
    body, hit, _ = cache.cached_cubin(
        "source", IDENTITY, lambda: (ELF + b"2", {}), cache=tmp_path
    )
    assert (body, hit) == (ELF + b"2", False)


def test_cache_rejects_a_non_cubin(tmp_path):
    with pytest.raises(RuntimeError, match="CUBIN"):
        cache.cached_cubin("source", IDENTITY, lambda: (b"text", {}), cache=tmp_path)
    assert not list(tmp_path.glob("*.cubin"))


def reply(source, identity, body, **changes):
    header = dict(
        source_sha256=worker.digest(source.encode()),
        identity=identity,
        length=len(body),
        sha256=worker.digest(body),
        **{name: 0 for name in worker.TELEMETRY},
    )
    header.update(changes)
    encoded = json.dumps(header).encode()
    return struct.pack("!I", len(encoded)) + encoded + body


def test_worker_reply_is_checked_against_the_request():
    good = reply("source", IDENTITY, ELF)
    body, telemetry = worker.parse(good, "source", IDENTITY)
    assert body == ELF
    assert set(telemetry) == set(worker.TELEMETRY)
    for bad in (
        reply("other", IDENTITY, ELF),
        reply("source", dict(IDENTITY, arch="x"), ELF),
        reply("source", IDENTITY, ELF, sha256="0" * 64),
        reply("source", IDENTITY, b"not elf"),
        reply("source", IDENTITY, ELF, nvrtc_seconds="slow"),
        good[:3],
    ):
        with pytest.raises(RuntimeError):
            worker.parse(bad, "source", IDENTITY)


ADD_ONE = """
extern "C" __global__ void add_one(int *values, int count) {
    int index = blockIdx.x * blockDim.x + threadIdx.x;
    if (index < count) {
        values[index] += 1;
    }
}
"""


def test_kernel_compiles_caches_and_runs(tmp_path):
    torch = pytest.importorskip("torch")
    if not torch.cuda.is_available():
        pytest.skip("needs CUDA")
    from mtgai.cuda.module import KernelModule

    cold = KernelModule(ADD_ONE, cache_dir=tmp_path)
    values = torch.arange(100, dtype=torch.int32, device="cuda")
    cold.launch("add_one", [values, 100], 100)
    torch.cuda.synchronize()
    assert values.tolist() == list(range(1, 101))
    assert cold.timings["cubin_cache_hit"] is False
    assert cold.timings["nvrtc_seconds"] > 0

    warm = KernelModule(ADD_ONE, cache_dir=tmp_path, stack_bytes=4096)
    assert warm.timings["cubin_cache_hit"] is True
    assert warm.source_evidence == cold.source_evidence
    with pytest.raises(RuntimeError, match="kernel lookup"):
        warm.launch("missing", [], 1)
