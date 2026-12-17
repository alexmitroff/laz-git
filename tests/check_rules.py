"""Check the mechanically verifiable subset of LazGit's Pascal coding rules."""

import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
FLAGS = {"-Cr", "-Co", "-Ci", "-vwnh", "-Sew"}
ROUTINE = re.compile(r"^(?:class\s+)?(?:procedure|function|constructor|destructor)\s+([\w.]+)", re.I)
TOKEN = re.compile(r"'(?:''|[^'\n])*'|//[^\n]*|\{.*?\}|\(\*.*?\*\)", re.S)


def check_unit(path):
    source = (ROOT / path).read_text(encoding="utf-8-sig")

    # Mask strings and comments without changing line numbers or indentation.
    def mask(match):
        text = match.group()
        if text.startswith(("{$", "(*$")):
            return text
        return re.sub(r"[^\n]", " ", text)

    implementation = False
    routine = None
    for number, line in enumerate(TOKEN.sub(mask, source).splitlines(), 1):
        location = f"{path}:{number}"
        if re.search(r"\bgoto\b", line, re.I):
            yield f"{location}: rule 1: goto"
        for directive in re.findall(r"(?:\{|\(\*)\$(IF\w*|ELSEIF)\b([^}*]*)", line, re.I):
            if path == "integration/uPlatform.pas":
                continue
            if path == "form/uMessage.pas" and directive[1].strip().upper() == "LCLGTK2":
                continue
            yield f"{location}: rule 8: conditional outside platform or widget adapter"

        if line.strip().lower() == "implementation":
            implementation = True
        if not implementation:
            continue
        match = ROUTINE.match(line)
        if match:
            routine = match[1]
            start = number
        if routine and re.match(r"^end\s*;", line, re.I):
            length = number - start + 1
            if length > 60:
                yield f"{path}:{start}: rule 4: {routine} spans {length} lines (limit 60)"
            routine = None


def main():
    package = ET.parse(ROOT / "lazgit.lpk")
    options = package.find("./Package/CompilerOptions/Other/CustomOptions")
    missing = FLAGS.difference(options.get("Value", "").split() if options is not None else [])
    findings = []
    if missing:
        findings.append("lazgit.lpk: rule 10: missing " + " ".join(sorted(missing)))
    units = [node.attrib["Value"] for node in package.findall("./Package/Files/Item/Filename")
             if node.attrib["Value"].lower().endswith(".pas")]
    if not units:
        sys.exit("No Pascal units found in lazgit.lpk")
    for path in units:
        findings.extend(check_unit(path))
    for finding in findings:
        print(finding)
    print(f"Package units checked: {len(units)}. Findings: {len(findings)}.")
    return int(bool(findings))


if __name__ == "__main__":
    sys.exit(main())
