import os
import pytest
import run


@pytest.mark.parametrize("flags,expected", [
    ([], ("0", "0")),
    (["--control"], ("1", "0")),
    (["--setup"], ("0", "1")),
])
def test_launcher(monkeypatch, flags, expected):
    monkeypatch.setattr("sys.argv", ["run.py", *flags])
    for key in ["WEMO_HOST", "WEMO_ALLOW_WRITES", "WEMO_SETUP"]:
        monkeypatch.setenv(key, "1")
    def start(app, host, port):
        assert (app, host, port) == ("api:app", "127.0.0.1", 8000)
        assert "WEMO_HOST" not in os.environ
        assert (os.environ["WEMO_ALLOW_WRITES"], os.environ["WEMO_SETUP"]) == expected
    monkeypatch.setattr(run.uvicorn, "run", start)
    run.main()


def test_exclusive_modes(monkeypatch):
    monkeypatch.setattr("sys.argv", ["run.py", "--control", "--setup"])
    with pytest.raises(SystemExit):
        run.main()
