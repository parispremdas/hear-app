#!/usr/bin/env python3
"""Builds Verbatim/Resources/Licences.txt: everything Hear ships or relies on.

Run after changing the FluidAudio version. Reads the licence files from the
SwiftPM checkout in Tools/enginecheck, and NVIDIA's agreement from NVIDIA's own
page, because that agreement requires recipients to get a copy.
"""
import html, pathlib, re, subprocess

root = pathlib.Path(__file__).resolve().parents[2]
fa = root / "Tools/enginecheck/.build/checkouts/FluidAudio"
NVIDIA_URL = "https://www.nvidia.com/en-us/agreements/enterprise-software/nvidia-open-model-license/"


def nvidia_agreement() -> str:
    # curl, for the Mac's trusted certificates (python.org builds ship without any).
    page = subprocess.run(
        ["curl", "-sSfL", "--max-time", "60", "-A", "Mozilla/5.0", NVIDIA_URL],
        check=True, capture_output=True,
    ).stdout.decode("utf-8", "replace")
    page = re.sub(r"(?is)<(script|style|noscript|header|footer|nav)\b.*?</\1>", " ", page)
    page = re.sub(r"(?i)<(br|/p|/li|/h[1-6]|/div)\s*/?>", "\n", page)
    text = html.unescape(re.sub(r"<[^>]+>", "", page))
    lines = [re.sub(r"[ \t]+", " ", l).strip() for l in text.splitlines()]
    text = "\n".join(l for l in lines if l)
    # The agreement opens with its title and closes with its release date;
    # everything after that is the website's footer.
    start = text.find("NVIDIA Open Model License Agreement")
    close = re.search(r"Version Release Date: [^\n]+", text[start:])
    assert start >= 0 and close, "agreement's start or end not found"
    # One clause per paragraph: the app joins single line breaks into one flow.
    body = text[start : start + close.end()].replace("\n", "\n\n")
    assert "Licensed by NVIDIA Corporation under the NVIDIA Open Model License" in body, "notice not found"
    assert len(body) > 4000, f"agreement looks truncated ({len(body)} chars)"
    return body


sections = [
    ("Hear's speech model",
     "Licensed by NVIDIA Corporation under the NVIDIA Open Model License\n\n"
     "Hear downloads the Parakeet Unified speech model (parakeet-unified-en-0.6b, NVIDIA) as a Core ML "
     "conversion by Fluid Inference: huggingface.co/FluidInference/parakeet-unified-en-0.6b-coreml. "
     "Fluid Inference releases its conversion under CC-BY-4.0: creativecommons.org/licenses/by/4.0/. "
     "The converted files were modified from NVIDIA's original to run on Apple devices.\n\n"
     f"The agreement follows. It is also at {NVIDIA_URL}\n\n" + nvidia_agreement()),
    ("FluidAudio (Apache License 2.0)",
     "github.com/FluidInference/FluidAudio\n\n" + (fa / "LICENSE").read_text()),
]
third = fa / "ThirdPartyLicenses"
for title, rel in [
    ("fastcluster", "fastcluster-LICENSE.md"),
    ("text-processing-rs", "NemoTextProcessing-LICENSE.md"),
    ("VBx", "vbx-LICENSE.md"),
    ("Japanese text frontend", "JapaneseG2P-LICENSE.md"),
    ("Spanish and French text frontends", "KokoroAneSpanishFrenchG2P-LICENSE.md"),
    ("Kokoro Core ML: notice", "KokoroANE-v3/NOTICE"),
    ("Kokoro Core ML: conversion licence", "KokoroANE-v3/conversion-LICENSE"),
    ("Kokoro Core ML: original licence", "KokoroANE-v3/mattmireles-LICENSE"),
]:
    sections.append((title, (third / rel).read_text()))

out = root / "Verbatim/Resources/Licences.txt"
out.write_text("\n\n".join(f"=== {t} ===\n\n{b.strip()}" for t, b in sections) + "\n")
print(f"{out.relative_to(root)}: {out.stat().st_size} bytes, {len(sections)} sections")
