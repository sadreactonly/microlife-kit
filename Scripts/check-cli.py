"""Offline smoke tests for the compiled CLI. Uses only synthetic data."""

from pathlib import Path
import subprocess
import sys
import tempfile


def main():
    binary = Path(sys.argv[1]).resolve()

    def run(*args):
        return subprocess.run([binary, *args], capture_output=True, text=True)

    assert run("--help").returncode == 0
    assert run("unknown").returncode != 0
    with tempfile.TemporaryDirectory() as directory:
        path = Path(directory) / "example.bpframe"
        body = b"0001" + b"0" * 28 + b"24022909300000000481407800000000"
        frame = b"\x06" + body + f"{sum(body) % 256:02X}".encode()
        path.write_bytes(frame)
        result = run("decode", path)
        assert result.returncode == 0, result.stderr
        assert result.stdout.splitlines()[-1].split() == [
            "1", "2024-02-29", "09:30", "120", "80", "72", "Standard", "Unknown"
        ]
        for marker in (b"2", b"\x02"):
            mam = body[:42] + marker + body[43:]
            path.write_bytes(b"\x06" + mam + f"{sum(mam) % 256:02X}".encode())
            result = run("decode", path)
            assert result.returncode == 0 and result.stdout.split()[-2:] == ["MAM", "Unknown"]
        for malformed in (frame[:-1], frame + b"x", frame[:-2] + b"ZZ", b"x" * 6500):
            path.write_bytes(malformed)
            result = run("decode", path)
            assert result.returncode != 0 and result.stderr and not result.stdout
    print("Offline CLI checks passed")


if __name__ == "__main__":
    main()
