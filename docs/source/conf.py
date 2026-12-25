"""Sphinx configuration for ahb5_pio documentation.

Integrates:
  - Doxygen + Breathe (RTL module/port XML + PeakRDL C headers)
  - sphinxcontrib-wavedrom (offline WaveDrom timing diagrams via wavedrompy)
  - Symbolator (SVG hardware block diagrams under _static/diagrams)
  - PeakRDL (optional Markdown/HTML CSR register map)
"""

from __future__ import annotations

import importlib.util
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

project = "ahb5_pio"
author = "Mohamed AARAB"
release = "0.1.0"
copyright = f"Mohamed AARAB (MIT)"

extensions = [
    "breathe",
    "sphinxcontrib.wavedrom",
]

if importlib.util.find_spec("myst_parser") is not None:
    extensions.append("myst_parser")

# Breathe -> Doxygen XML bridge
breathe_projects = {
    "ahb5_pio": str(ROOT / "build" / "docs" / "doxygen" / "xml"),
}
breathe_default_project = "ahb5_pio"

# Render WaveDrom diagrams offline into SVG (works air-gapped in Docker & CI)
render_using_wavedrompy = True

templates_path = ["_templates"]
exclude_patterns = ["_build", "Thumbs.db", ".DS_Store"]
html_static_path = ["_static"]

if importlib.util.find_spec("furo") is not None:
    html_theme = "furo"
else:
    html_theme = "alabaster"
