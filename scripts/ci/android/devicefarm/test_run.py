import subprocess
from pathlib import Path


def test_run():
    here = Path(__file__).parent
    subprocess.run(["bash", str(here / "run.sh"), "app.apk", str(here / "data"), "/tmp/out", "master"], check=True)
