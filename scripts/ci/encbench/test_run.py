import subprocess
from pathlib import Path


def test_run():
    here = Path(__file__).parent
    subprocess.run(["bash", str(here / "devicefarm.sh"), "app.apk", "/tmp/out"], check=True)
