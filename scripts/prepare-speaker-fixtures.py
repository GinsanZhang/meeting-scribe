#!/usr/bin/env python3
"""Create reproducible, labelled synthetic speech files; never record a device."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import tempfile


def duration(path):
    if not path.is_file() or path.stat().st_size <= 4096:
        return 0
    info = subprocess.run(["/usr/bin/afinfo", str(path)], check=True, capture_output=True, text=True).stdout
    match = re.search(r"estimated duration:\s*([\d.]+)", info)
    return float(match.group(1)) if match else 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--language", choices=["chinese", "english"], default="chinese")
    args = parser.parse_args()
    root = Path("/private/tmp/meeting-scribe-speaker-check")
    root.mkdir(parents=True, exist_ok=True)
    chinese_a = "我们计划先完成验收，再确认上线时间。测试报告会在周三上午交付，需要客户明确确认。"
    english_a = "We plan to finish testing before confirming the launch date. The test report is due on Wednesday morning, and the client must confirm acceptance."
    fixtures = {
        "chinese": [("tingting-a", "Tingting", chinese_a),
                    ("tingting-b", "Tingting", "这次会议主要核对交付安排。负责人会补充测试结果，也会整理还没有解决的问题。"),
                    ("meijia-a", "Meijia", chinese_a)],
        "english": [("daniel-a", "Daniel", english_a),
                    ("daniel-b", "Daniel", "The purpose of this meeting is to review delivery arrangements. We will collect the test results and list the questions that still need a decision."),
                    ("samantha-a", "Samantha", english_a)],
    }[args.language]
    metadata = []
    for name, voice, text in fixtures:
        target = root / (name + ".caf")
        seconds = duration(target)
        if seconds < 3:
            with tempfile.TemporaryDirectory(prefix="synthesis-", dir=root) as temporary:
                intermediate = Path(temporary) / "speech.aiff"
                converted = Path(temporary) / "speech.caf"
                subprocess.run(["/usr/bin/say", "-v", voice, "-o", str(intermediate), text], check=True)
                subprocess.run(["/usr/bin/afconvert", "-f", "caff", "-d", "LEF32@16000", "-c", "1", str(intermediate), str(converted)], check=True)
                seconds = duration(converted)
                if seconds < 3:
                    raise RuntimeError("System speech service produced no usable audio; no fixture was replaced.")
                converted.replace(target)
        metadata.append({"name": name, "voice": voice, "text": text, "audioSeconds": seconds,
                         "sha256": hashlib.sha256(target.read_bytes()).hexdigest()})
    report = {"source": "macOS built-in synthetic speech; no microphone",
              "system": subprocess.run(["/usr/bin/sw_vers"], check=True, capture_output=True, text=True).stdout.strip(),
              "fixtures": metadata}
    (root / (args.language + "-fixtures.json")).write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
    print(json.dumps(metadata, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
