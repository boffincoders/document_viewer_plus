#!/usr/bin/env python3
"""Generates the small PDF fixtures used by tests and the example app.

Writes to test/fixtures/ and example/assets/documents/:
  sample.pdf     three pages of different sizes with large page labels
  rotated.pdf    one page with /Rotate 90
  corrupt.pdf    a PDF header followed by garbage
  article.pdf    three pages of wrapped prose, for text search and summaries
  sample.docx    two DOCX pages with styled text, a table, an image, an
                 external link and a javascript: link (must be neutralised)
  encrypted.pdf  sample.pdf encrypted with the user password "secret"
                 (needs qpdf; kept when it exists, since qpdf output varies;
                 delete it to regenerate)

Usage: python3 scripts/generate_fixtures.py
"""

import io
import pathlib
import struct
import zipfile
import zlib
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


# --- DOCX ---------------------------------------------------------------

W = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
R = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"


def docx_png(width, height, rgb):
    raw = b"".join(b"\x00" + bytes(rgb) * width for _ in range(height))

    def chunk(kind, data):
        body = kind + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body))

    return (b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw))
            + chunk(b"IEND", b""))


def docx_run(text, bold=False, italic=False, color=None, size=None):
    props = ""
    if bold:
        props += "<w:b/>"
    if italic:
        props += "<w:i/>"
    if color:
        props += f'<w:color w:val="{color}"/>'
    if size:
        props += f'<w:sz w:val="{size}"/>'
    rpr = f"<w:rPr>{props}</w:rPr>" if props else ""
    return f'<w:r>{rpr}<w:t xml:space="preserve">{text}</w:t></w:r>'


def para(*runs, style=None):
    ppr = f'<w:pPr><w:pStyle w:val="{style}"/></w:pPr>' if style else ""
    return f"<w:p>{ppr}{''.join(runs)}</w:p>"


def link(rid, text):
    return (f'<w:hyperlink r:id="{rid}"><w:r><w:rPr><w:color w:val="0563C1"/>'
            f'<w:u w:val="single"/></w:rPr><w:t>{text}</w:t></w:r></w:hyperlink>')


def table(rows):
    border = "".join(f'<w:{s} w:val="single" w:sz="4" w:color="888888"/>'
                     for s in ("top", "left", "bottom", "right", "insideH", "insideV"))
    body = "".join(
        "<w:tr>" + "".join(
            f'<w:tc><w:tcPr><w:tcW w:w="3000" w:type="dxa"/></w:tcPr>{para(docx_run(c, bold=i == 0))}</w:tc>'
            for c in row) + "</w:tr>"
        for i, row in enumerate(rows))
    return f'<w:tbl><w:tblPr><w:tblBorders>{border}</w:tblBorders></w:tblPr>{body}</w:tbl>'


def image(rid, cx, cy):
    return (
        '<w:p><w:r><w:drawing><wp:inline xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing">'
        f'<wp:extent cx="{cx}" cy="{cy}"/><wp:docPr id="1" name="Picture 1"/>'
        '<a:graphic xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">'
        '<a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">'
        '<pic:pic xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture">'
        '<pic:nvPicPr><pic:cNvPr id="1" name="square.png"/><pic:cNvPicPr/></pic:nvPicPr>'
        f'<pic:blipFill><a:blip r:embed="{rid}"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>'
        f'<pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="{cx}" cy="{cy}"/></a:xfrm>'
        '<a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic>'
        '</a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>')


def build_docx():
    page_break = '<w:p><w:r><w:br w:type="page"/></w:r></w:p>'
    body = "".join([
        para(docx_run("Quarterly Field Report", size=48), style="Heading1"),
        para(docx_run("This sample document checks "), docx_run("bold", bold=True), docx_run(", "),
             docx_run("italic", italic=True), docx_run(" and "), docx_run("coloured", color="C00000"),
             docx_run(" text, a table, an image and links.")),
        table([["Region", "Visits", "Notes"], ["North", "12", "Clear roads"],
               ["South", "9", "Heavy rain"]]),
        para(docx_run("An embedded image follows.")),
        image("rIdImg", 914400, 914400),
        para(docx_run("External link: "), link("rIdWeb", "example.com")),
        para(docx_run("Script link: "), link("rIdJs", "do not run")),
        page_break,
        para(docx_run("Second page", size=40), style="Heading1"),
        para(docx_run("The second page exists so page counts and page navigation can be tested.")),
        '<w:sectPr><w:pgSz w:w="12240" w:h="15840"/>'
        '<w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440"/></w:sectPr>',
    ])
    document = (f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
                f'<w:document xmlns:w="{W}" xmlns:r="{R}"><w:body>{body}</w:body></w:document>')
    styles = (f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:styles xmlns:w="{W}">'
              '<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/>'
              '<w:rPr><w:sz w:val="22"/></w:rPr></w:style>'
              '<w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/>'
              '<w:basedOn w:val="Normal"/><w:pPr><w:spacing w:after="200"/></w:pPr>'
              '<w:rPr><w:b/><w:color w:val="1F4E79"/></w:rPr></w:style></w:styles>')
    rels = (f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
            f'<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
            f'<Relationship Id="rIdStyles" Type="{R}/styles" Target="styles.xml"/>'
            f'<Relationship Id="rIdImg" Type="{R}/image" Target="media/square.png"/>'
            f'<Relationship Id="rIdWeb" Type="{R}/hyperlink" Target="https://example.com/" TargetMode="External"/>'
            f'<Relationship Id="rIdJs" Type="{R}/hyperlink" Target="javascript:alert(1)" TargetMode="External"/>'
            '</Relationships>')
    root_rels = ('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
                 '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
                 f'<Relationship Id="rId1" Type="{R}/officeDocument" Target="word/document.xml"/>'
                 '</Relationships>')
    types = ('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
             '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
             '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
             '<Default Extension="xml" ContentType="application/xml"/>'
             '<Default Extension="png" ContentType="image/png"/>'
             '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
             '<Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>'
             '</Types>')
    fixed = (1980, 1, 1, 0, 0, 0)  # deterministic output
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w", zipfile.ZIP_DEFLATED) as z:
        for name, data in [("[Content_Types].xml", types), ("_rels/.rels", root_rels),
                           ("word/document.xml", document), ("word/styles.xml", styles),
                           ("word/_rels/document.xml.rels", rels),
                           ("word/media/square.png", docx_png(64, 64, (46, 125, 50)))]:
            info = zipfile.ZipInfo(name, fixed)
            info.compress_type = zipfile.ZIP_DEFLATED
            z.writestr(info, data if isinstance(data, bytes) else data.encode())
    return buffer.getvalue()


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
    docx = build_docx()

    for directory in OUTPUTS:
        directory.mkdir(parents=True, exist_ok=True)
        (directory / "sample.pdf").write_bytes(sample)
        (directory / "rotated.pdf").write_bytes(rotated)
        (directory / "corrupt.pdf").write_bytes(corrupt)
        (directory / "article.pdf").write_bytes(article)
        (directory / "sample.docx").write_bytes(docx)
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
