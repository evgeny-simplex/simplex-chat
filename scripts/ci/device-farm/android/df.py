#!/usr/bin/env python3

import argparse
import json
import os
import pathlib
import re
import subprocess
import sys
import time
import urllib.request
import zipfile

REGION = "us-west-2"
SAMPLE_APP = "arn:aws:devicefarm:us-west-2::upload:100e31a8-12ac-11e9-ab14-d763b5a3a933"
UPLOADS = [
    ("APPIUM_NODE_TEST_PACKAGE", "picture-experiment-tests.zip"),
    ("APPIUM_NODE_TEST_SPEC", "testspec.yml"),
]
MINUTES = re.compile(r"PICTURE_EXPERIMENT_MINUTES=(\d+)")


def aws(*args: str) -> dict:
    command = [os.environ.get("AWS_CLI", "aws"), "devicefarm", *args, "--region", REGION, "--output", "json"]
    out = subprocess.run(command, check=True, capture_output=True, text=True).stdout
    return json.loads(out) if out.strip() else {}


def project() -> str:
    arn = os.environ.get("DEVICE_FARM_PROJECT")
    if not arn:
        sys.exit("DEVICE_FARM_PROJECT must name the ARN of the Device Farm project")
    return arn


def upload(kind: str, path: str) -> str:
    created = aws("create-upload", "--project-arn", project(), "--name", pathlib.Path(path).name, "--type", kind)["upload"]
    subprocess.run(["curl", "-fsS", "-T", path, created["url"]], check=True)
    while True:
        got = aws("get-upload", "--arn", created["arn"])["upload"]
        if got["status"] in ("SUCCEEDED", "FAILED"):
            break
        time.sleep(5)
    print(json.dumps({key: got.get(key) for key in ("arn", "name", "type", "status", "message")}, indent=2), flush=True)
    if got["status"] != "SUCCEEDED":
        sys.exit(f"the upload of {path} {got['status']}: {got.get('message')}")
    return got["arn"]


def schedule(name: str, device: str, app: str, package: str, spec: str, minutes: int, test_type: str = "APPIUM_NODE") -> str:
    scheduled = aws(
        "schedule-run",
        "--project-arn",
        project(),
        "--name",
        name,
        "--app-arn",
        app,
        "--device-selection-configuration",
        json.dumps({"filters": [{"attribute": "ARN", "operator": "IN", "values": [device]}], "maxDevices": 1}),
        "--test",
        json.dumps({"type": test_type, "testPackageArn": package, "testSpecArn": spec}),
        "--execution-configuration",
        json.dumps({"jobTimeoutMinutes": minutes, "videoCapture": False}),
    )["run"]
    print(json.dumps({key: scheduled.get(key) for key in ("arn", "name", "status", "type", "platform", "jobTimeoutMinutes")}, indent=2), flush=True)
    return scheduled["arn"]


def wait(run_arn: str) -> dict:
    previous = None
    while True:
        current = aws("get-run", "--arn", run_arn)["run"]
        state = (current["status"], current.get("result"))
        if state != previous:
            print(time.strftime("%H:%M:%S"), current["status"], current.get("result"), current.get("deviceMinutes"), flush=True)
            previous = state
        if current["status"] == "COMPLETED":
            keys = ("arn", "status", "result", "message", "counters", "deviceMinutes", "started", "stopped", "jobTimeoutMinutes")
            print(json.dumps({key: current.get(key) for key in keys}, indent=2, default=str), flush=True)
            return current
        time.sleep(20)


def artifacts(run_arn: str, directory: str) -> None:
    folder = pathlib.Path(directory)
    folder.mkdir(parents=True, exist_ok=False)
    for job in aws("list-jobs", "--arn", run_arn)["jobs"]:
        for kind in ("FILE", "LOG"):
            for i, artifact in enumerate(aws("list-artifacts", "--arn", job["arn"], "--type", kind)["artifacts"]):
                name = f"{kind}-{i:02d}-{artifact['name']}.{artifact['extension']}".replace("/", "_").replace(" ", "_")
                print(kind, artifact["type"], name, flush=True)
                if artifact["type"] == "VIDEO":
                    continue
                with urllib.request.urlopen(artifact["url"]) as response:
                    (folder / name).write_bytes(response.read())
                if artifact["type"] == "CUSTOMER_ARTIFACT":
                    with zipfile.ZipFile(folder / name) as archive:
                        archive.extractall(folder / "customer")


def delete_upload(arn: str) -> None:
    aws("delete-upload", "--arn", arn)
    print("deleted", arn, flush=True)


def run(files: str, device: str, folder: str, name: str) -> None:
    directory = pathlib.Path(files)
    found = MINUTES.search((directory / "testspec.yml").read_text())
    if not found:
        sys.exit(f"{directory / 'testspec.yml'} names no PICTURE_EXPERIMENT_MINUTES")
    uploads = []
    try:
        for kind, file in UPLOADS:
            uploads.append(upload(kind, str(directory / file)))
        run_arn = schedule(name, device, SAMPLE_APP, *uploads, int(found.group(1)) + 2)
        result = wait(run_arn)
        artifacts(run_arn, folder)
        print("result:", result.get("result"), "device minutes:", result.get("deviceMinutes"), flush=True)
    finally:
        for arn in uploads:
            delete_upload(arn)


def main() -> None:
    parser = argparse.ArgumentParser(description="Device Farm runs of the picture experiment on an Android device, with the AWS CLI.")
    commands = parser.add_subparsers(dest="command", required=True)
    command = commands.add_parser("run", help="upload the test package and the test spec, schedule with Device Farm's sample app, wait, download the artifacts, delete the uploads")
    command.add_argument("files", help="the directory of picture-experiment-app.apk, picture-experiment-tests.zip and testspec.yml")
    command.add_argument("device", help="the device's ARN")
    command.add_argument("folder", help="a new directory for the artifacts")
    command.add_argument("--name", default="picture-experiment")
    command = commands.add_parser("upload", help="upload a file and print its ARN")
    command.add_argument("type", help="such as ANDROID_APP, APPIUM_NODE_TEST_PACKAGE, APPIUM_NODE_TEST_SPEC")
    command.add_argument("file")
    command = commands.add_parser("schedule", help="schedule a run on one device")
    for argument in ("name", "device", "app", "package", "spec"):
        command.add_argument(argument)
    command.add_argument("minutes", type=int, help="the job's time limit")
    command.add_argument("--type", default="APPIUM_NODE", dest="test_type")
    command = commands.add_parser("wait", help="wait until a run completes")
    command.add_argument("run")
    command = commands.add_parser("artifacts", help="download a run's artifacts into a new directory")
    command.add_argument("run")
    command.add_argument("folder")
    command = commands.add_parser("delete-upload", help="delete an upload")
    command.add_argument("arn")
    args = parser.parse_args()
    if args.command == "run":
        run(args.files, args.device, args.folder, args.name)
    elif args.command == "upload":
        print(upload(args.type, args.file))
    elif args.command == "schedule":
        schedule(args.name, args.device, args.app, args.package, args.spec, args.minutes, args.test_type)
    elif args.command == "wait":
        wait(args.run)
    elif args.command == "artifacts":
        artifacts(args.run, args.folder)
    elif args.command == "delete-upload":
        delete_upload(args.arn)


if __name__ == "__main__":
    main()
