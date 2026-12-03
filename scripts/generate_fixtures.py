#!/usr/bin/env python3
"""Generates the small PDF fixtures used by tests and the example app.

Writes to test/fixtures/ and example/assets/documents/:
  sample.pdf     three pages of different sizes with large page labels
  rotated.pdf    one page with /Rotate 90
  corrupt.pdf    a PDF header followed by garbage
  article.pdf    three pages of wrapped prose, for text search and summaries
  encrypted.pdf  sample.pdf encrypted with the user password "secret"
                 (needs qpdf; kept when it exists, since qpdf output varies;
                 delete it to regenerate)

Usage: python3 scripts/generate_fixtures.py
"""

import pathlib
import shutil
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUTPUTS = [ROOT / "test" / "fixtures", ROOT / "example" / "assets" / "documents"]

LETTER = (612, 792)
A5 = (420, 595)
LANDSCAPE = (792, 612)

# Header band colors (RGB 0..1) per page.
COLORS = [(0.12, 0.33, 0.62), (0.80, 0.45, 0.10), (0.20, 0.55, 0.30)]


def page_stream(label, size, color):
    width, height = size
    band = 90
    r, g, b = color
    return (
        f"{r} {g} {b} rg 0 {height - band} {width} {band} re f\n"
        f"0.92 0.92 0.92 rg 40 60 {width - 80} {height - band - 120} re f\n"
        f"BT /F1 48 Tf 1 1 1 rg 40 {height - 65} Td ({label}) Tj ET\n"
        f"BT /F1 14 Tf 0.2 0.2 0.2 rg 40 30 Td "
        f"(document_viewer_plus test fixture) Tj ET\n"
    ).encode("latin-1")


ARTICLE = [
    "Rainwater Harvesting in Small Towns",
    "Rainwater harvesting collects the water that falls on roofs and stores it "
    "for later use. Small towns adopt it because it lowers demand on the public "
    "supply during dry months. A typical household system has gutters, a first "
    "flush filter, a storage tank and a simple pump.",
    "The size of the storage tank decides how useful a system is. A tank that is "
    "too small overflows after the first heavy storm, while a tank that is too "
    "large is expensive and rarely fills. Most towns size the tank from roof "
    "area and the average monthly rainfall.",
    "Water quality is the main concern for residents. Roof water is safe for "
    "gardens, toilets and washing machines without treatment. Drinking water "
    "needs filtration and disinfection, and the tank must be cleaned every year.",
    "Costs and Savings",
    "A household system costs about the same as a new washing machine. The "
    "savings depend on rainfall, tank size and local water prices. In the pilot "
    "town, families with a storage tank used thirty percent less water from the "
    "public supply.",
    "Town councils can encourage rainwater harvesting with small grants. The "
    "pilot town paid half the cost of each storage tank and offered free "
    "installation advice. Within two years, one in five homes had a system.",
    "Maintenance and Long Term Results",
    "Maintenance is simple but easy to forget. Gutters must be cleared of leaves, "
    "the first flush filter must be emptied after storms, and the pump needs a "
    "check before summer. Councils that send seasonal reminders see fewer "
    "failed systems.",
    "After five years, the pilot town reported lower peak demand, fewer water "
    "restrictions and strong support from residents. Rainwater harvesting did "
    "not replace the public supply, but it made the town more resilient during "
    "droughts.",
]


def wrap(text, width):
    words, lines, line = text.split(), [], ""
    for word in words:
        candidate = f"{line} {word}".strip()
        if len(candidate) > width and line:
            lines.append(line)
            line = word
        else:
            line = candidate
    if line:
        lines.append(line)
    return lines


def article_pages():
    """Splits ARTICLE into pages of wrapped lines: list of (lines, heading_flags)."""
    pages, current = [], []
    per_page = 15
    for index, block in enumerate(ARTICLE):
        heading = index == 0 or len(block.split()) <= 6
        block_lines = [(block, True)] if heading else [(l, False) for l in wrap(block, 80)]
        if len(current) + len(block_lines) + 1 > per_page:
            pages.append(current)
            current = []
        current.extend(block_lines)
        current.append(("", False))
    if current:
        pages.append(current)
    return pages


def text_stream(lines, size):
    width, height = size
    out = [f"BT 72 {height - 72} Td 16 TL"]
    for text, heading in lines:
        escaped = text.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")
        font = "/F1 15 Tf" if heading else "/F1 11 Tf"
        out.append(f"{font} ({escaped}) Tj T*")
    out.append("ET")
    return ("\n".join(out) + "\n").encode("latin-1")


def build_text_pdf(pages, size=LETTER):
    pdf_pages = [(None, size, None, 0, text_stream(lines, size)) for lines in pages]
    return build_pdf(pdf_pages)


def build_pdf(pages):
    """pages: list of (label, (w, h), color, rotate)."""
    objects = []

    def add(body):
        objects.append(body)
        return len(objects)

    font = add(b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
    pages_id = len(objects) + 2 * len(pages) + 1  # written after the pages
    kids = []
    for entry in pages:
        label, size, color, rotate = entry[:4]
        stream = entry[4] if len(entry) > 4 else page_stream(label, size, color)
        content = add(
            b"<< /Length %d >>\nstream\n" % len(stream) + stream + b"endstream"
        )
        rotate_entry = f" /Rotate {rotate}" if rotate else ""
        page = add(
            (
                f"<< /Type /Page /Parent {pages_id} 0 R "
                f"/MediaBox [0 0 {size[0]} {size[1]}]{rotate_entry} "
                f"/Resources << /Font << /F1 {font} 0 R >> >> "
                f"/Contents {content} 0 R >>"
            ).encode("latin-1")
        )
        kids.append(page)
    kid_refs = " ".join(f"{k} 0 R" for k in kids)
    actual_pages = add(
        f"<< /Type /Pages /Kids [{kid_refs}] /Count {len(kids)} >>".encode("latin-1")
    )
    assert actual_pages == pages_id, (actual_pages, pages_id)
    catalog = add(f"<< /Type /Catalog /Pages {pages_id} 0 R >>".encode("latin-1"))

    out = bytearray(b"%PDF-1.4\n%\xe2\xe3\xcf\xd3\n")
    offsets = []
    for number, body in enumerate(objects, start=1):
        offsets.append(len(out))
        out += f"{number} 0 obj\n".encode() + body + b"\nendobj\n"
    xref = len(out)
    out += f"xref\n0 {len(objects) + 1}\n0000000000 65535 f \n".encode()
    for offset in offsets:
        out += f"{offset:010d} 00000 n \n".encode()
    out += (
        f"trailer\n<< /Size {len(objects) + 1} /Root {catalog} 0 R >>\n"
        f"startxref\n{xref}\n%%EOF\n"
    ).encode()
    return bytes(out)


def main():
    sample = build_pdf(
        [
            ("Page 1", LETTER, COLORS[0], 0),
            ("Page 2", A5, COLORS[1], 0),
            ("Page 3", LANDSCAPE, COLORS[2], 0),
        ]
    )
    rotated = build_pdf([("Rotated", LETTER, COLORS[0], 90)])
    corrupt = b"%PDF-1.4\n" + bytes(range(256)) * 4
    article = build_text_pdf(article_pages())

    for directory in OUTPUTS:
        directory.mkdir(parents=True, exist_ok=True)
        (directory / "sample.pdf").write_bytes(sample)
        (directory / "rotated.pdf").write_bytes(rotated)
        (directory / "corrupt.pdf").write_bytes(corrupt)
        (directory / "article.pdf").write_bytes(article)
        encrypted = directory / "encrypted.pdf"
        # qpdf uses a random salt, so keep an existing file to avoid churn.
        if encrypted.exists():
            pass
        elif shutil.which("qpdf"):
            subprocess.run(
                [
                    "qpdf",
                    "--encrypt",
                    "secret",
                    "owner-secret",
                    "256",
                    "--",
                    str(directory / "sample.pdf"),
                    str(encrypted),
                ],
                check=True,
            )
        else:
            print("warning: qpdf not found; encrypted.pdf not regenerated", file=sys.stderr)
        print(f"wrote fixtures to {directory.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
