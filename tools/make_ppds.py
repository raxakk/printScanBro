#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Writes one PPD per model in ppd/models.txt, based on the DCP-7030 PPD."""
import pathlib
import sys

root = pathlib.Path(__file__).resolve().parent.parent
template = (root / "ppd/Brother-DCP-7030-printScanBro.ppd").read_text("latin-1")
models = [line.strip() for line in (root / "ppd/models.txt").read_text().splitlines()
          if line.strip() and not line.startswith("#")]
out = pathlib.Path(sys.argv[1])
out.mkdir(parents=True, exist_ok=True)
for number, model in enumerate(models):
    text = template.replace("DCP-7030", model)
    text = text.replace('"PSB7030.PPD"', f'"PSB{number:04d}.PPD"')
    (out / f"{model}.ppd").write_text(text, "latin-1")
