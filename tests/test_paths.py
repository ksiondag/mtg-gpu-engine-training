from pathlib import Path

from mtgai import paths


def test_data_root_defaults_beside_the_code(monkeypatch):
    monkeypatch.delenv(paths.DATA_ROOT_VARIABLE, raising=False)
    assert paths.data_root() == paths.REPOSITORY / ".local"


def test_data_root_follows_the_environment(monkeypatch, tmp_path):
    monkeypatch.setenv(paths.DATA_ROOT_VARIABLE, str(tmp_path))
    assert paths.data_root() == tmp_path.resolve()
    assert paths.data_path("tapes", "a.json") == tmp_path.resolve() / "tapes/a.json"
    assert isinstance(paths.data_path(), Path)
