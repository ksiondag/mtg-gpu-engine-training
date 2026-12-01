"""The content gate must reject each known problem and accept ordinary code.

Forbidden samples are assembled from pieces so this file passes the gate.
"""

import gzip
import importlib.util
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location(
    "content_gate", ROOT / "tools/content_gate.py"
)
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)

J = "".join
REJECTED_TEXT = {
    "private-key": J(["-----BEGIN OPENSSH ", "PRIVATE KEY-----"]),
    "aws-key": J(["AKIA", "ABCDEFGHIJKLMNOP"]),
    "github-token": J(["ghp", "_", "a" * 36]),
    "api-key": J(["sk-", "proj-", "b" * 40]),
    "slack-token": J(["xoxb", "-1234567890-abcdef"]),
    "wireguard-key": J(["PrivateKey = ", "c" * 43, "="]),
    "password": J(["password", ' = "hunter2secret"']),
    "bearer-token": J(["Authorization: Bearer ", "d" * 30]),
    "jwt": J(["eyJ", "e" * 12, ".eyJ", "f" * 12, ".", "g" * 12]),
    "home-path": J(["/home", "/someone/Projects/x"]),
    "private-ip": J(["ssh 192.", "168.1.20"]),
    "email": J(["contact someone", "@", "gmail.com"]),
    "uuid": J(["12345678-1234-1234-", "1234-123456789abc"]),
    "flavor-or-art": J(['{"flavor', '_text": "..."}']),
}

ACCEPTED_TEXT = [
    "loss = logits @ weights.T  # matrix product, not an address",
    "PRIVATE_ZONE = 3  # hidden cards in a private library",
    "'Whenever a creature with flying attacks, you may draw a card.': Effect.DRAW,",
    "token = create_token(controller, power=1, toughness=1)",
    'path = data_root() / "tapes" / "game-0001.json.gz"',
    "author = 'someone@users.noreply.github.com'",
    "seed 2026111811000000 sha256 e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
    "host = '127.0.0.1'; peer = '10.0.0.1 is not matched by the private range rule'",
]


NO_PRIVATE = ([], {}, [])


def findings(tmp_path, name, data, private=None):
    path = tmp_path / name
    path.parent.mkdir(parents=True, exist_ok=True)
    if isinstance(data, str):
        path.write_text(data)
    else:
        path.write_bytes(data)
    return gate.check_file(tmp_path, name, private or NO_PRIVATE, [])


@pytest.mark.parametrize("rule", sorted(REJECTED_TEXT))
def test_rejects_each_known_problem(tmp_path, rule):
    found = findings(
        tmp_path, "mtgai/example.py", "x = 1\n" + REJECTED_TEXT[rule] + "\n"
    )
    assert [f[2] for f in found] == [rule]
    assert found[0][1] == 2


def test_every_rule_has_a_rejection_case():
    assert set(REJECTED_TEXT) == set(gate.RULES)


@pytest.mark.parametrize("text", ACCEPTED_TEXT)
def test_accepts_ordinary_engine_text(tmp_path, text):
    assert findings(tmp_path, "mtgai/example.py", text + "\n") == []


@pytest.mark.parametrize(
    "name",
    [
        "mtgai/cache.pyc",
        "native/kernel.so",
        "weights/model.pt",
        "fixtures/state.pickle",
        "fixtures/cases.tar.gz",
        "art/card.png",
        ".local/run/result.json",
        "mtgai/__pycache__/x.py",
    ],
)
def test_rejects_binaries_archives_and_local_data(tmp_path, name):
    rules = {f[2] for f in findings(tmp_path, name, "ok\n")}
    assert rules & {"forbidden-type", "forbidden-path"}


def test_rejects_oversized_files(tmp_path):
    found = findings(tmp_path, "fixtures/big.json", b"0" * (gate.MAX_BYTES + 1))
    assert [f[2] for f in found] == ["too-large"]


def test_gzip_that_unpacks_too_large_is_rejected_without_a_full_scan(tmp_path):
    packed = gzip.compress(b"0" * (gate.MAX_UNPACKED + 1))
    assert len(packed) < gate.MAX_BYTES
    found = findings(tmp_path, "tapes/huge.json.gz", packed)
    assert [f[2] for f in found] == ["too-large"]


def test_scans_inside_gzip(tmp_path):
    payload = gzip.compress(("ok\n" + REJECTED_TEXT["home-path"]).encode())
    found = findings(tmp_path, "tapes/game.json.gz", payload)
    assert [f[2] for f in found] == ["home-path"]
    assert (
        findings(
            tmp_path, "tapes/clean.json.gz", gzip.compress(b'{"inputs": [[17, 1]]}')
        )
        == []
    )


def test_private_strings_match_content_and_paths_without_being_printed(tmp_path):
    secret = J(["zeb", "ulon"])
    private = ([secret], {}, [])
    found = findings(tmp_path, "docs/notes.md", f"runs on {secret.upper()}\n", private)
    assert [(f[1], f[2]) for f in found] == [(1, "private-string")]
    assert secret not in found[0][3]
    by_path = findings(tmp_path, f"docs/{secret}.md", "ok\n", private)
    assert [f[2] for f in by_path] == ["private-string"]


def test_private_rules_file_adds_strings_patterns_and_paths(tmp_path, monkeypatch):
    rules = tmp_path / "private.txt"
    rules.write_text(
        "# comment\n"
        "Some Host\n"
        "regex widget-id \\bWIDGET_[0-9]{4}\\b\n"
        "path ^scratch[0-9]+/\n"
    )
    monkeypatch.setenv("MTGAI_PRIVATE_RULES", str(rules))
    private = gate.private_rules()
    assert private[0] == ["some host"]
    assert list(private[1]) == ["widget-id"]
    found = findings(tmp_path, "mtgai/x.py", "a\nid = WIDGET_0042\n", private)
    assert [(f[1], f[2], f[3]) for f in found] == [
        (2, "private-pattern", "matches private rule widget-id")
    ]
    by_path = findings(tmp_path, "scratch7/notes.py", "ok\n", private)
    assert [f[2] for f in by_path] == ["private-path"]
    assert findings(tmp_path, "mtgai/y.py", "WIDGET_42\n", private) == []


def test_missing_private_rules_file_means_generic_rules_only(tmp_path, monkeypatch):
    monkeypatch.setenv("MTGAI_PRIVATE_RULES", str(tmp_path / "absent.txt"))
    assert gate.private_rules() == ([], {}, [])


def test_malformed_private_regex_line_is_an_error(tmp_path, monkeypatch):
    rules = tmp_path / "private.txt"
    rules.write_text("regex only-a-name\n")
    monkeypatch.setenv("MTGAI_PRIVATE_RULES", str(rules))
    with pytest.raises(SystemExit):
        gate.private_rules()


def test_allowances_need_a_reason_and_apply_by_rule_and_path(tmp_path):
    (tmp_path / gate.ALLOW_FILE).write_text("uuid docs/*.md # format example\n")
    allow = gate.load_allowances(tmp_path)
    assert gate.allowed(allow, "uuid", "docs/format.md")
    assert not gate.allowed(allow, "uuid", "mtgai/x.py")
    assert not gate.allowed(allow, "email", "docs/format.md")
    (tmp_path / gate.ALLOW_FILE).write_text("uuid docs/*.md\n")
    with pytest.raises(SystemExit):
        gate.load_allowances(tmp_path)


def test_candidate_root_mode_reports_and_fails(tmp_path, capsys):
    (tmp_path / "ok.py").write_text("x = 1\n")
    assert gate.main(["--root", str(tmp_path)]) == 0
    (tmp_path / "bad.py").write_text(REJECTED_TEXT["home-path"] + "\n")
    assert gate.main(["--root", str(tmp_path)]) == 1
    assert "bad.py:1: home-path" in capsys.readouterr().out


def test_this_repository_passes():
    assert gate.main(["--all"]) == 0


def test_commit_message_is_checked_like_file_content(tmp_path):
    message = tmp_path / "COMMIT_EDITMSG"
    message.write_text("Add a parser\n\nRead fixtures from the data root.\n")
    assert gate.main(["--message", str(message)]) == 0
    message.write_text(
        "Add a parser\n\nCopied from " + REJECTED_TEXT["home-path"] + "\n"
    )
    assert gate.main(["--message", str(message)]) == 1


def test_commit_message_comments_and_verbose_diff_are_ignored(tmp_path):
    message = tmp_path / "COMMIT_EDITMSG"
    message.write_text(
        "Add a parser\n"
        "# Please enter the commit message. " + REJECTED_TEXT["email"] + "\n"
        "# ------------------------ >8 ------------------------\n"
        "diff --git a/x b/x\n+" + REJECTED_TEXT["home-path"] + "\n"
    )
    assert gate.commit_message_text(message) == "Add a parser"
    assert gate.main(["--message", str(message)]) == 0


def test_private_rules_apply_to_commit_messages(tmp_path, monkeypatch, capsys):
    rules = tmp_path / "private.txt"
    rules.write_text("regex widget-id \\bWIDGET_[0-9]{4}\\b\n")
    monkeypatch.setenv("MTGAI_PRIVATE_RULES", str(rules))
    message = tmp_path / "COMMIT_EDITMSG"
    message.write_text("Fix the importer\n\nSeen on WIDGET_0042.\n")
    assert gate.main(["--message", str(message)]) == 1
    assert "<commit message>:3: private-pattern" in capsys.readouterr().out
