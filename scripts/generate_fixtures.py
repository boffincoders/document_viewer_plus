#!/usr/bin/env python3
"""Generates the small PDF fixtures used by tests and the example app.

Writes to test/fixtures/ and example/assets/documents/:
  sample.pdf     three pages of different sizes with large page labels
  rotated.pdf    one page with /Rotate 90
  corrupt.pdf    a PDF header followed by garbage
  article.pdf    three pages of wrapped prose, for text search and summaries
  sample.docx    two DOCX pages with styled text, a table, an image, an
                 external link and a javascript: link (must be neutralised)
  sample.pptx    two slides: title, grouped text, a picture, an external
                 link, a javascript: link and a link to the other slide
  sample.xlsx    two sheets: cached formula, shared strings, an inline
                 string, an external link and a javascript: link
  sample.xls     Excel 97-2003 workbook with one of everything that is read:
                 see xls_fixture.py
  encrypted.xls  (not in the example gallery) an Excel 97-2003 workbook with
                 a password
  sample.ppt     PowerPoint 97-2003 presentation with one of everything that
                 is read: see ppt_fixture.py
  sample.doc     Word 97-2003 text with a page break (reading pages)
  formatted.doc  Word 97-2003 with styles, lists, a table, a picture, a link,
                 a footnote, a header, a footer and two sections
  drawings.doc   Word 97-2003 with a floating picture, WMF and EMF pictures,
                 text boxes, shapes, a group and a drawing in the header
  table.wmf      (not in the example gallery) the WMF picture of drawings.doc
  chart.emf      (not in the example gallery) the EMF picture of drawings.doc
  damaged.doc    formatted.doc with its list levels cut off (text only)
  formats.xlsx   (not in the example gallery) a sheet of numbers with custom
                 and built-in number formats (date, currency, time, percent,
                 decimals, thousands, negatives in parentheses) and a
                 "Layout" sheet: column widths, a hidden column and row, a
                 tall row, text running into empty cells, wrapped text, a
                 number too wide for its column, top alignment
  encrypted.xlsx an OLE package with EncryptedPackage, named like a workbook
  outline.pdf    three pages and a two-level outline, plus one entry with
                 no destination (not shown in the example gallery)
  encrypted.pdf  sample.pdf encrypted with the user password "secret"
                 (needs qpdf; kept when it exists, since qpdf output varies;
                 delete it to regenerate)
  colorful.pdf   two poster pages of flat color with bookmarks, for the
                 example gallery
  colorful.docx  a shaded heading, a striped picture and a colored table
  colorful.pptx  two slides of filled shapes
  colorful.xlsx  a sheet of filled cells (the gallery thumbnail) and a
                 second sheet of season colors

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

import doc_fixture
import metafile_fixture
import ppt_fixture
import xls_fixture

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUTPUTS = [ROOT / "test" / "fixtures", ROOT / "example" / "assets" / "documents"]

LETTER = (612, 792)

# The class of a Word document, which the root of its file names.
SLIDES_CLASS = bytes.fromhex("108d81649b4fcf1186ea00aa00b929e8")
WORD_CLASS = bytes.fromhex("0609020000000000c000000000000046")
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


def _pdf_literal(text):
    escaped = text.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")
    return f"({escaped})"


def _visible_outline(nodes):
    total = 0
    for _, _, children in nodes:
        total += 1 + (_visible_outline(children) if children else 0)
    return total


def _write_outline(add, set_body, outline, page_ids):
    """outline: list of (title, page index or None, children)."""
    outlines_id = add(b"<< /Type /Outlines >>")

    def write_level(nodes, parent_id):
        item_ids = [add(b"<< >>") for _ in nodes]
        for index, (title, page_index, children) in enumerate(nodes):
            child_ids = write_level(children, item_ids[index]) if children else []
            parts = [f"/Title {_pdf_literal(title)}", f"/Parent {parent_id} 0 R"]
            if page_index is not None:
                parts.append(f"/Dest [{page_ids[page_index]} 0 R /Fit]")
            if child_ids:
                parts.append(f"/First {child_ids[0]} 0 R")
                parts.append(f"/Last {child_ids[-1]} 0 R")
                parts.append(f"/Count {_visible_outline(children)}")
            if index > 0:
                parts.append(f"/Prev {item_ids[index - 1]} 0 R")
            if index + 1 < len(item_ids):
                parts.append(f"/Next {item_ids[index + 1]} 0 R")
            set_body(item_ids[index], ("<< " + " ".join(parts) + " >>").encode("latin-1"))
        return item_ids

    top = write_level(outline, outlines_id)
    set_body(
        outlines_id,
        (
            f"<< /Type /Outlines /First {top[0]} 0 R /Last {top[-1]} 0 R "
            f"/Count {_visible_outline(outline)} >>"
        ).encode("latin-1"),
    )
    return outlines_id


def build_pdf(pages, outline=None):
    """pages: list of (label, (w, h), color, rotate).

    outline, when set, is a list of (title, zero-based page or None, children)
    written after the page tree and linked from the catalog.
    """
    objects = []

    def add(body):
        objects.append(body)
        return len(objects)

    def set_body(number, body):
        objects[number - 1] = body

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
    outlines_id = (
        _write_outline(add, set_body, outline, kids) if outline else None
    )
    outlines_entry = f" /Outlines {outlines_id} 0 R" if outlines_id else ""
    catalog = add(
        f"<< /Type /Catalog /Pages {pages_id} 0 R{outlines_entry} >>".encode("latin-1")
    )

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


NS_REL = "http://schemas.openxmlformats.org/package/2006/relationships"
NS_OFFICE = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
CT = "http://schemas.openxmlformats.org/package/2006/content-types"


def _zip(parts):
    fixed = (1980, 1, 1, 0, 0, 0)
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w", zipfile.ZIP_DEFLATED) as archive:
        for name, data in parts:
            info = zipfile.ZipInfo(name, fixed)
            info.compress_type = zipfile.ZIP_DEFLATED
            archive.writestr(info, data if isinstance(data, bytes) else data.encode())
    return buffer.getvalue()


def _rels(pairs):
    body = "".join(
        f'<Relationship Id="{rid}" Type="{NS_OFFICE}/{kind}" Target="{target}"'
        + (' TargetMode="External"' if external else "")
        + "/>"
        for rid, kind, target, external in pairs
    )
    return (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<Relationships xmlns="{NS_REL}">{body}</Relationships>'
    )


def build_xlsx():
    shared = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" count="3" uniqueCount="3">'
        "<si><t>Rainwater</t></si><si><t>Cost</t></si><si><t>Tank</t></si></sst>"
    )
    workbook = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
        f'xmlns:r="{NS_OFFICE}"><sheets>'
        '<sheet name="Budget" sheetId="1" r:id="rId1"/>'
        '<sheet name="Notes" sheetId="2" r:id="rId2"/>'
        "</sheets></workbook>"
    )
    budget = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
        f'xmlns:r="{NS_OFFICE}"><sheetData>'
        '<row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c></row>'
        '<row r="2"><c r="A2" t="s"><v>2</v></c><c r="B2"><v>120</v></c></row>'
        '<row r="3"><c r="A3" t="inlineStr"><is><t>Pump</t></is></c>'
        "<c r=\"B3\"><f>B2*2</f><v>240</v></c></row>"
        "</sheetData><hyperlinks>"
        '<hyperlink ref="A1" r:id="rIdLink"/>'
        '<hyperlink ref="B1" r:id="rIdJs"/>'
        "</hyperlinks></worksheet>"
    )
    notes = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
        '<sheetData><row r="1"><c r="A1" t="inlineStr"><is>'
        "<t>Drinking water needs filtration.</t></is></c></row></sheetData></worksheet>"
    )
    types = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<Types xmlns="{CT}">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
        "</Types>"
    )
    return _zip([
        ("[Content_Types].xml", types),
        ("_rels/.rels", _rels([("rId1", "officeDocument", "xl/workbook.xml", False)])),
        ("xl/workbook.xml", workbook),
        ("xl/sharedStrings.xml", shared),
        ("xl/_rels/workbook.xml.rels", _rels([
            ("rId1", "worksheet", "worksheets/sheet1.xml", False),
            ("rId2", "worksheet", "worksheets/sheet2.xml", False),
        ])),
        ("xl/worksheets/sheet1.xml", budget),
        ("xl/worksheets/sheet2.xml", notes),
        ("xl/worksheets/_rels/sheet1.xml.rels", _rels([
            ("rIdLink", "hyperlink", "https://example.com/water", True),
            ("rIdJs", "hyperlink", "javascript:alert(1)", True),
        ])),
    ])


def build_formats_xlsx():
    main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
    # Style index -> numFmtId. 164-166 are custom formats below; the rest
    # are Excel built-ins.
    format_ids = [0, 164, 2, 165, 166, 10, 3, 39, 15, 0]
    xfs = "".join(
        f'<xf numFmtId="{fid}" fontId="0" fillId="0" borderId="0" xfId="0"'
        + (' applyNumberFormat="1"' if fid else "")
        + "/>"
        for fid in format_ids
    )
    # 10: wrap text, 11: right aligned, 12: top aligned.
    alignments = ['wrapText="1"', 'horizontal="right"', 'vertical="top"']
    xfs += "".join(
        '<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0" '
        f'applyAlignment="1"><alignment {a}/></xf>'
        for a in alignments
    )
    format_ids += [0] * len(alignments)
    styles = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<styleSheet xmlns="{main}">'
        '<numFmts count="3">'
        '<numFmt numFmtId="164" formatCode="mm/dd/yy;@"/>'
        '<numFmt numFmtId="165" formatCode="&quot;€&quot;#,##0.00"/>'
        '<numFmt numFmtId="166" formatCode="h:mm;@"/>'
        "</numFmts>"
        '<fonts count="1"><font><sz val="11"/></font></fonts>'
        '<fills count="1"><fill><patternFill patternType="none"/></fill></fills>'
        f'<cellXfs count="{len(format_ids)}">{xfs}</cellXfs>'
        "</styleSheet>"
    )
    workbook = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<workbook xmlns="{main}" xmlns:r="{NS_OFFICE}"><sheets>'
        '<sheet name="Formats" sheetId="1" r:id="rId1"/>'
        '<sheet name="Layout" sheetId="2" r:id="rId3"/>'
        "</sheets></workbook>"
    )
    # (cell, style index, stored value)
    cells = [
        ("A1", 1, "42736"),  # 01/01/17
        ("B1", 2, "100"),  # 100.00
        ("C1", 3, "1234.5"),  # €1,234.50
        ("D1", 4, "0.45833333333333331"),  # 11:00
        ("E1", 5, "0.1"),  # 10.00%
        ("F1", 6, "1234567"),  # 1,234,567
        ("G1", 7, "-1234.5"),  # (1,234.50)
        ("H1", 8, "42737"),  # 2-Jan-17
        ("I1", 9, "0.30000000000000004"),  # General: 0.3
    ]
    row = "".join(f'<c r="{ref}" s="{style}"><v>{value}</v></c>' for ref, style, value in cells)
    sheet = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<worksheet xmlns="{main}"><sheetData>'
        f'<row r="1">{row}</row>'
        '<row r="2"><c r="A2" s="1" t="inlineStr"><is><t>Due</t></is></c></row>'
        "</sheetData></worksheet>"
    )
    def text(ref, value, style=0):
        return f'<c r="{ref}" s="{style}" t="inlineStr"><is><t>{value}</t></is></c>'

    # Column A is wide, B narrow, D hidden; row 2 is tall, row 3 hidden.
    layout = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<worksheet xmlns="{main}">'
        '<sheetFormatPr defaultRowHeight="15"/>'
        '<cols><col min="1" max="1" width="30.7109375" customWidth="1"/>'
        '<col min="2" max="2" width="5" customWidth="1"/>'
        '<col min="4" max="4" width="9" hidden="1"/></cols>'
        "<sheetData>"
        f'<row r="1">{text("A1", "Short")}<c r="B1"><v>123456789</v></c></row>'
        f'<row r="2" ht="40" customHeight="1">{text("A2", "Top", 12)}</row>'
        f'<row r="3" hidden="1">{text("A3", "Hidden row")}</row>'
        f'<row r="4">{text("B4", "This text runs across the empty cells")}'
        f'{text("F4", "Stop")}</row>'
        f'<row r="5">{text("C5", "Wrapped text that needs several lines", 10)}</row>'
        f'<row r="6">{text("C6", "Right aligned text runs left", 11)}</row>'
        "</sheetData></worksheet>"
    )
    types = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<Types xmlns="{CT}">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
        "</Types>"
    )
    return _zip([
        ("[Content_Types].xml", types),
        ("_rels/.rels", _rels([("rId1", "officeDocument", "xl/workbook.xml", False)])),
        ("xl/workbook.xml", workbook),
        ("xl/styles.xml", styles),
        ("xl/worksheets/sheet2.xml", layout),
        ("xl/_rels/workbook.xml.rels", _rels([
            ("rId1", "worksheet", "worksheets/sheet1.xml", False),
            ("rId2", "styles", "styles.xml", False),
            ("rId3", "worksheet", "worksheets/sheet2.xml", False),
        ])),
        ("xl/worksheets/sheet1.xml", sheet),
    ])


A = "http://schemas.openxmlformats.org/drawingml/2006/main"
P = "http://schemas.openxmlformats.org/presentationml/2006/main"


def _shape(text, x, y, cx, cy, extra="", link=None):
    click = f'<a:hlinkClick r:id="{link}"/>' if link else ""
    return (
        "<p:sp><p:spPr><a:xfrm>"
        f'<a:off x="{x}" y="{y}"/><a:ext cx="{cx}" cy="{cy}"/>'
        "</a:xfrm><a:solidFill><a:srgbClr val=\"1F4E79\"/></a:solidFill></p:spPr>"
        "<p:txBody><a:p><a:r>"
        f'<a:rPr sz="2400" b="1">{click}<a:solidFill><a:srgbClr val="FFFFFF"/></a:solidFill></a:rPr>'
        f"<a:t>{text}</a:t></a:r></a:p></p:txBody>{extra}</p:sp>"
    )


def build_pptx():
    slide_cx, slide_cy = 12192000, 6858000
    presentation = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<p:presentation xmlns:p="{P}" xmlns:r="{NS_OFFICE}" xmlns:a="{A}">'
        f'<p:sldSz cx="{slide_cx}" cy="{slide_cy}"/>'
        '<p:sldIdLst><p:sldId id="256" r:id="rId1"/><p:sldId id="257" r:id="rId2"/></p:sldIdLst>'
        "</p:presentation>"
    )
    picture = (
        "<p:pic><p:nvPicPr><p:cNvPr id=\"4\" name=\"dot\"/></p:nvPicPr>"
        '<p:blipFill><a:blip r:embed="rIdImg"/></p:blipFill><p:spPr><a:xfrm>'
        '<a:off x="1828800" y="3657600"/><a:ext cx="9525" cy="9525"/>'
        "</a:xfrm></p:spPr></p:pic>"
    )
    group = (
        "<p:grpSp><p:grpSpPr><a:xfrm>"
        '<a:off x="8000000" y="1905000"/><a:ext cx="4000000" cy="800000"/>'
        '<a:chOff x="0" y="0"/><a:chExt cx="4000000" cy="800000"/>'
        "</a:xfrm></p:grpSpPr>"
        + _shape("Grouped note", 0, 0, 3000000, 600000)
        + "</p:grpSp>"
    )
    slide1 = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<p:sld xmlns:p="{P}" xmlns:a="{A}" xmlns:r="{NS_OFFICE}"><p:cSld>'
        '<p:bg><p:bgPr><a:solidFill><a:srgbClr val="FFFFFF"/></a:solidFill></p:bgPr></p:bg>'
        "<p:spTree><p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/></p:nvGrpSpPr><p:grpSpPr/>"
        + _shape("Rainwater Harvesting", 457200, 365760, 9144000, 1200000)
        + _shape("Read more", 457200, 1800000, 3000000, 600000, link="rIdWeb")
        + _shape("Do not run", 457200, 2500000, 3000000, 600000, link="rIdJs")
        + group
        + picture
        + "</p:spTree></p:cSld></p:sld>"
    )
    slide2 = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<p:sld xmlns:p="{P}" xmlns:a="{A}" xmlns:r="{NS_OFFICE}"><p:cSld>'
        "<p:spTree><p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/></p:nvGrpSpPr><p:grpSpPr/>"
        + _shape("A storage tank holds the water.", 457200, 457200, 9144000, 1200000)
        + _shape("Back to start", 457200, 2000000, 3000000, 600000, link="rIdBack")
        + "</p:spTree></p:cSld></p:sld>"
    )
    types = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<Types xmlns="{CT}">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Default Extension="png" ContentType="image/png"/>'
        '<Override PartName="/ppt/presentation.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml"/>'
        "</Types>"
    )
    return _zip([
        ("[Content_Types].xml", types),
        ("_rels/.rels", _rels([("rId1", "officeDocument", "ppt/presentation.xml", False)])),
        ("ppt/presentation.xml", presentation),
        ("ppt/_rels/presentation.xml.rels", _rels([
            ("rId1", "slide", "slides/slide1.xml", False),
            ("rId2", "slide", "slides/slide2.xml", False),
        ])),
        ("ppt/slides/slide1.xml", slide1),
        ("ppt/slides/slide2.xml", slide2),
        ("ppt/slides/_rels/slide1.xml.rels", _rels([
            ("rIdWeb", "hyperlink", "https://example.com/water", True),
            ("rIdJs", "hyperlink", "javascript:alert(1)", True),
            ("rIdImg", "image", "../media/dot.png", False),
        ])),
        ("ppt/slides/_rels/slide2.xml.rels", _rels([
            ("rIdBack", "slide", "slide1.xml", False),
        ])),
        ("ppt/media/dot.png", docx_png(1, 1, (31, 78, 121))),
    ])


def _ole_entry(name, kind, start, size):
    data = bytearray(128)
    encoded = (name + "\0").encode("utf-16le")
    data[: len(encoded)] = encoded
    struct.pack_into("<H", data, 0x40, len(encoded))
    data[0x42] = kind
    for offset in (0x44, 0x48, 0x4C):
        struct.pack_into("<I", data, offset, 0xFFFFFFFF)
    struct.pack_into("<I", data, 0x74, start & 0xFFFFFFFF)
    struct.pack_into("<I", data, 0x78, size & 0xFFFFFFFF)
    return data


def compound_file(streams, linked=False, root_class=b""):
    """A CFB v3 file. With `linked`, the root names its streams, as real files do.
    `root_class` is the class id of the root, which some readers check."""
    mini = 64
    sector = 512
    end = 0xFFFFFFFE
    free = 0xFFFFFFFF
    mini_blob = bytearray()
    locations = []
    large = []
    for name, payload in streams:
        if len(payload) >= 4096:
            large.append((name, payload))
            continue
        if not payload:
            locations.append((name, end, 0))
            continue
        start = len(mini_blob) // mini
        pad = (mini - len(payload) % mini) % mini
        mini_blob.extend(payload)
        mini_blob.extend(bytes(pad))
        locations.append((name, start, len(payload)))
    logical = len(mini_blob)
    if logical % sector:
        mini_blob.extend(bytes(sector - logical % sector))
    data_sectors = len(mini_blob) // sector
    fat = [free] * (sector // 4)
    fat[0] = end
    fat[1] = end
    fat[2] = end
    for index in range(data_sectors):
        fat[3 + index] = end if index == data_sectors - 1 else 4 + index
    blob = bytearray()
    for name, payload in large:
        start = 3 + data_sectors + len(blob) // sector
        count = (len(payload) + sector - 1) // sector
        for index in range(count):
            fat[start + index] = end if index == count - 1 else start + index + 1
        blob.extend(payload + bytes(count * sector - len(payload)))
    mini_fat = [free] * (sector // 4)
    for _name, start, size in locations:
        if size <= 0:
            continue
        count = (size + mini - 1) // mini
        for index in range(count - 1):
            mini_fat[start + index] = start + index + 1
        mini_fat[start + count - 1] = end
    directory = bytearray(sector)
    root_start = 3 if data_sectors else end
    entries = [_ole_entry("Root Entry", 5, root_start, logical)]
    entries.extend(_ole_entry(name, 2, start, size) for name, start, size in locations)
    at = 3 + data_sectors
    for name, payload in large:
        entries.append(_ole_entry(name, 2, at, len(payload)))
        at += (len(payload) + sector - 1) // sector
    if linked:
        # Siblings are ordered by the length of their names, then by name.
        names = [name for name, _start, _size in locations] + [name for name, _payload in large]
        order = sorted(range(1, len(entries)), key=lambda i: (len(names[i - 1]), names[i - 1].upper()))
        struct.pack_into("<I", entries[0], 0x4C, order[0])
        for left, right in zip(order, order[1:]):
            struct.pack_into("<I", entries[left], 0x48, right)
    entries[0][0x50 : 0x50 + len(root_class)] = root_class
    for index, entry in enumerate(entries):
        directory[index * 128 : (index + 1) * 128] = entry
    header = bytearray(512)
    header[0:8] = bytes([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1])
    struct.pack_into("<H", header, 0x18, 0x003E)
    struct.pack_into("<H", header, 0x1A, 0x0003)
    struct.pack_into("<H", header, 0x1C, 0xFFFE)
    struct.pack_into("<H", header, 0x1E, 9)
    struct.pack_into("<H", header, 0x20, 6)
    struct.pack_into("<I", header, 0x2C, 1)
    struct.pack_into("<I", header, 0x30, 1)
    struct.pack_into("<I", header, 0x38, 4096)
    struct.pack_into("<I", header, 0x3C, 2)
    struct.pack_into("<I", header, 0x40, 1)
    struct.pack_into("<I", header, 0x44, end)
    struct.pack_into("<I", header, 0x4C, 0)
    for index in range(1, 109):
        struct.pack_into("<I", header, 0x4C + index * 4, free)

    def sector_bytes(values):
        return b"".join(struct.pack("<I", value) for value in values)

    return bytes(header) + sector_bytes(fat) + bytes(directory) + sector_bytes(mini_fat) + bytes(mini_blob) + bytes(blob)


def build_doc():
    text = (
        "Rainwater harvesting\r"
        "A storage tank collects runoff.\r\f"
        "Maintenance is simple.\r"
    )
    ccp = len(text)
    word = bytearray(1024 + ccp * 2)
    struct.pack_into("<H", word, 0, 0xA5EC)
    struct.pack_into("<H", word, 2, 0x00C1)
    struct.pack_into("<H", word, 0x0A, 0x1200)  # fWhichTblStm | fExtChar
    struct.pack_into("<H", word, 0x0C, 0x00BF)
    struct.pack_into("<H", word, 32, 0x000E)
    struct.pack_into("<H", word, 62, 0x0016)
    struct.pack_into("<i", word, 76, ccp)
    struct.pack_into("<H", word, 152, 0x005D)
    struct.pack_into("<I", word, 418, 0)
    struct.pack_into("<I", word, 422, 21)
    encoded = text.encode("utf-16le")
    word[1024 : 1024 + len(encoded)] = encoded
    clx = bytearray(25)
    clx[0] = 2
    struct.pack_into("<I", clx, 1, 16)
    struct.pack_into("<i", clx, 5, 0)
    struct.pack_into("<i", clx, 9, ccp)
    struct.pack_into("<I", clx, 15, 1024)
    return compound_file([("WordDocument", bytes(word)), ("1Table", bytes(clx))])


def build_drawings_doc():
    return word_file(*doc_fixture.write_drawings())


def build_formatted_doc(damaged=False):
    return word_file(*doc_fixture.write(damaged), damaged=damaged)


def word_file(word, table, data, damaged=False):
    return compound_file(
        # A damaged table stream ends where its lists are cut off.
        [("WordDocument", word.ljust(4096, b"\0")),
         ("1Table", table if damaged else table.ljust(4096, b"\0")),
         ("Data", data.ljust(4096, b"\0"))],
        linked=True,
        root_class=WORD_CLASS,
    )


def _xml(text):
    return text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


def _hex_byte(value):
    return max(0, min(255, int(round(value))))


def _png(width, height, pixel):
    """An RGB PNG. pixel(x, y) returns a 3-tuple of bytes."""
    raw = bytearray()
    for y in range(height):
        raw.append(0)
        for x in range(width):
            raw.extend(pixel(x, y))

    def chunk(kind, data):
        body = kind + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body))

    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
        + chunk(b"IDAT", zlib.compress(bytes(raw)))
        + chunk(b"IEND", b"")
    )


def _pdf_color(hex_color):
    return " ".join(f"{int(hex_color[i:i + 2], 16) / 255:.3f}" for i in (0, 2, 4))


def _pdf_fill(hex_color):
    return f"{_pdf_color(hex_color)} rg\n"


def _pdf_rect(x, y, width, height):
    return f"{x:.1f} {y:.1f} {width:.1f} {height:.1f} re f\n"


def _pdf_text(text, x, y, size, hex_color):
    escaped = text.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")
    return (
        f"BT /F1 {size} Tf {_pdf_color(hex_color)} rg "
        f"1 0 0 1 {x:.1f} {y:.1f} Tm ({escaped}) Tj ET\n"
    )


# Saturated colors shared by the colorful samples. Dark enough for white text
# on the named swatches, and distinct enough to read at thumbnail size.
_SWATCHES = (
    ("Coral", "E15A4A"),
    ("Teal", "0E8A84"),
    ("Gold", "E0A100"),
    ("Iris", "5B4BDB"),
    ("Fern", "2E8B57"),
    ("Sky", "2F6FBF"),
)


def _poster_page():
    width, height = LETTER
    parts = [_pdf_fill("14324F"), _pdf_rect(0, 0, width, height)]
    band = width / len(_SWATCHES)
    for index, (_, color) in enumerate(_SWATCHES):
        parts.append(_pdf_fill(color))
        parts.append(_pdf_rect(index * band, height - 44, band, 44))
    parts.append(_pdf_text("Color Studio", 40, 690, 36, "FFFFFF"))
    parts.append(_pdf_text("A gallery sample with flat color", 40, 658, 14, "D6E4F0"))
    labels = (("24", "Coral"), ("18", "Teal"), ("31", "Gold"), ("12", "Iris"))
    card_colors = ("E15A4A", "0E8A84", "E0A100", "5B4BDB")
    # Gold is light; its label stays dark so it stays readable.
    card_ink = ("FFFFFF", "FFFFFF", "3A2A00", "FFFFFF")
    for index, ((number, name), color, ink) in enumerate(zip(labels, card_colors, card_ink)):
        x = 36 + index * 144
        parts.append(_pdf_fill(color))
        parts.append(_pdf_rect(x, 470, 128, 156))
        parts.append(_pdf_text(number, x + 36, 560, 28, ink))
        parts.append(_pdf_text(name, x + 28, 512, 14, ink))
    parts.append(_pdf_text("This week", 40, 430, 14, "FFFFFF"))
    bars = (
        ("North", 430, "E15A4A"),
        ("South", 300, "0E8A84"),
        ("East", 470, "E0A100"),
        ("West", 220, "5B4BDB"),
        ("Lake", 380, "2E8B57"),
    )
    for index, (name, bar, color) in enumerate(bars):
        y = 384 - index * 34
        parts.append(_pdf_text(name, 40, y + 4, 11, "D6E4F0"))
        parts.append(_pdf_fill(color))
        parts.append(_pdf_rect(110, y, bar, 20))
    for index, (_, color) in enumerate(_SWATCHES):
        parts.append(_pdf_fill(color))
        parts.append(_pdf_rect(36 + index * 92, 48, 80, 52))
    return "".join(parts).encode("latin-1")


def _seasons_page():
    width, height = LETTER
    parts = [_pdf_fill("F6F1E7"), _pdf_rect(0, 0, width, height)]
    parts.append(_pdf_text("Seasons", 40, height - 78, 32, "14324F"))
    panels = (
        ("Spring", "1F8A5B", "FFFFFF", 36, 380),
        ("Summer", "E0A100", "3A2A00", 314, 380),
        ("Autumn", "E15A4A", "FFFFFF", 36, 92),
        ("Winter", "2F6FBF", "FFFFFF", 314, 92),
    )
    for name, color, ink, x, y in panels:
        parts.append(_pdf_fill(color))
        parts.append(_pdf_rect(x, y, 262, 272))
        parts.append(_pdf_text(name, x + 24, y + 220, 22, ink))
    return "".join(parts).encode("latin-1")


def build_scanned_pdf():
    """A page with text, then one that has only drawn shapes, like a scan."""
    width, height = LETTER
    scan = "".join(
        [
            _pdf_fill("F6F1E7"),
            _pdf_rect(0, 0, width, height),
            _pdf_fill("14324F"),
            _pdf_rect(72, 600, 180, 24),
            _pdf_rect(270, 600, 120, 24),
        ]
    ).encode("latin-1")
    return build_pdf(
        [("Typed page", LETTER, COLORS[0], 0), ("Scan", LETTER, None, 0, scan)]
    )


def build_colorful_pdf():
    return build_pdf(
        [
            ("Color", LETTER, None, 0, _poster_page()),
            ("Seasons", LETTER, None, 0, _seasons_page()),
        ],
        # Bookmarks, so the example's Outline button has something to show.
        outline=[
            ("Color Studio", 0, [("Swatches", 0, None)]),
            ("Seasons", 1, None),
        ],
    )


def _bands_png():
    colors = [tuple(int(color[i:i + 2], 16) for i in (0, 2, 4)) for _, color in _SWATCHES]
    width, height, band = 480, 140, 480 // len(colors)

    def pixel(x, y):
        return colors[min(x // band, len(colors) - 1)]

    return _png(width, height, pixel)


def _shaded_cell(text, fill, color="1A1A1A", bold=False, width=2200):
    run = docx_run(text, bold=bold, color=color, size=22)
    return (
        f'<w:tc><w:tcPr><w:tcW w:w="{width}" w:type="dxa"/>'
        f'<w:shd w:val="clear" w:color="auto" w:fill="{fill}"/></w:tcPr>'
        f"{para(run)}</w:tc>"
    )


def build_colorful_docx():
    page_break = '<w:p><w:r><w:br w:type="page"/></w:r></w:p>'
    banner = (
        '<w:p><w:pPr><w:shd w:val="clear" w:color="auto" w:fill="14324F"/>'
        '<w:spacing w:before="200" w:after="120"/></w:pPr>'
        f'{docx_run("Color Studio", bold=True, color="FFFFFF", size=56)}</w:p>'
    )
    intro = para(
        docx_run(
            "Flat color for the example gallery: a banner, a picture and a table.",
            color="14324F",
            size=22,
        )
    )
    header = (
        "<w:tr>"
        + _shaded_cell("Color", "14324F", color="FFFFFF", bold=True)
        + _shaded_cell("Sample", "14324F", color="FFFFFF", bold=True, width=3200)
        + _shaded_cell("Share", "14324F", color="FFFFFF", bold=True, width=1600)
        + "</w:tr>"
    )
    body_rows = "".join(
        "<w:tr>"
        + _shaded_cell(name, color, color="FFFFFF" if color != "E0A100" else "3A2A00", bold=True)
        + _shaded_cell(note, "F6F1E7", width=3200)
        + _shaded_cell(share, "FFF4E0", width=1600)
        + "</w:tr>"
        for name, color, note, share in (
            ("Coral", "E15A4A", "Market stall", "24"),
            ("Teal", "0E8A84", "Harbor booth", "18"),
            ("Gold", "E0A100", "Grain sacks", "31"),
            ("Iris", "5B4BDB", "Dyed cloth", "12"),
            ("Fern", "2E8B57", "Herb crates", "16"),
            ("Sky", "2F6FBF", "Paper kites", "9"),
        )
    )
    table_xml = (
        '<w:tbl><w:tblPr><w:tblW w:w="9000" w:type="dxa"/></w:tblPr>'
        f"{header}{body_rows}</w:tbl>"
    )
    callouts = []
    for name, color, ink, sentence in (
        ("Spring", "1F8A5B", "FFFFFF", "Green rows open the square."),
        ("Summer", "E0A100", "3A2A00", "Gold light on the grain."),
        ("Autumn", "E15A4A", "FFFFFF", "Coral awnings along the street."),
        ("Winter", "2F6FBF", "FFFFFF", "Blue paper over the stalls."),
    ):
        callouts.append(
            '<w:p><w:pPr><w:shd w:val="clear" w:color="auto" w:fill="%s"/>'
            '<w:spacing w:before="160" w:after="160"/></w:pPr>'
            "%s%s</w:p>"
            % (
                color,
                docx_run(name, bold=True, color=ink, size=32),
                docx_run("  " + sentence, color=ink, size=22),
            )
        )
    body = "".join(
        [
            banner,
            intro,
            image("rIdImg", 5486400, 1600200),
            para(docx_run("")),
            table_xml,
            page_break,
            para(docx_run("Seasons", bold=True, color="14324F", size=48), style="Heading1"),
            *callouts,
            '<w:sectPr><w:pgSz w:w="12240" w:h="15840"/>'
            '<w:pgMar w:top="1000" w:right="1000" w:bottom="1000" w:left="1000"/></w:sectPr>',
        ]
    )
    document = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<w:document xmlns:w="{W}" xmlns:r="{R}"><w:body>{body}</w:body></w:document>'
    )
    styles = (
        f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:styles xmlns:w="{W}">'
        '<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/>'
        '<w:rPr><w:sz w:val="22"/></w:rPr></w:style>'
        '<w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/>'
        '<w:basedOn w:val="Normal"/><w:pPr><w:spacing w:after="200"/></w:pPr>'
        '<w:rPr><w:b/><w:color w:val="14324F"/></w:rPr></w:style></w:styles>'
    )
    rels = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        f'<Relationship Id="rIdStyles" Type="{R}/styles" Target="styles.xml"/>'
        f'<Relationship Id="rIdImg" Type="{R}/image" Target="media/bands.png"/>'
        "</Relationships>"
    )
    root_rels = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        f'<Relationship Id="rId1" Type="{R}/officeDocument" Target="word/document.xml"/>'
        "</Relationships>"
    )
    types = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Default Extension="png" ContentType="image/png"/>'
        '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
        '<Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>'
        "</Types>"
    )
    return _zip(
        [
            ("[Content_Types].xml", types),
            ("_rels/.rels", root_rels),
            ("word/document.xml", document),
            ("word/styles.xml", styles),
            ("word/_rels/document.xml.rels", rels),
            ("word/media/bands.png", _bands_png()),
        ]
    )


def _color_shape(lines, x, y, cx, cy, fill=None, text_color="FFFFFF", align="ctr", anchor="ctr"):
    """lines is a list of (text, size in hundredths of a point)."""
    paragraphs = []
    for text, size in lines:
        paragraphs.append(
            f'<a:p><a:pPr algn="{align}"/><a:r>'
            f'<a:rPr sz="{size}" b="1">'
            f'<a:solidFill><a:srgbClr val="{text_color}"/></a:solidFill></a:rPr>'
            f"<a:t>{_xml(text)}</a:t></a:r></a:p>"
        )
    if not paragraphs:
        paragraphs.append("<a:p/>")
    fill_xml = f'<a:solidFill><a:srgbClr val="{fill}"/></a:solidFill>' if fill else ""
    return (
        "<p:sp><p:spPr><a:xfrm>"
        f'<a:off x="{int(x)}" y="{int(y)}"/><a:ext cx="{int(cx)}" cy="{int(cy)}"/>'
        f"</a:xfrm>{fill_xml}</p:spPr>"
        f'<p:txBody><a:bodyPr anchor="{anchor}"/>'
        + "".join(paragraphs)
        + "</p:txBody></p:sp>"
    )


def _slide(background, shapes):
    return (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<p:sld xmlns:p="{P}" xmlns:a="{A}" xmlns:r="{NS_OFFICE}"><p:cSld>'
        f'<p:bg><p:bgPr><a:solidFill><a:srgbClr val="{background}"/></a:solidFill></p:bgPr></p:bg>'
        '<p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/></p:nvGrpSpPr><p:grpSpPr/>'
        + "".join(shapes)
        + "</p:spTree></p:cSld></p:sld>"
    )


def build_colorful_pptx():
    inch = 914400
    slide_cx, slide_cy = 12192000, 6858000
    presentation = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<p:presentation xmlns:p="{P}" xmlns:r="{NS_OFFICE}" xmlns:a="{A}">'
        f'<p:sldSz cx="{slide_cx}" cy="{slide_cy}"/>'
        '<p:sldIdLst><p:sldId id="256" r:id="rId1"/><p:sldId id="257" r:id="rId2"/></p:sldIdLst>'
        "</p:presentation>"
    )
    cards = []
    card_w = int(2.9 * inch)
    gap = int(0.2 * inch)
    left = int(0.4 * inch)
    for index, (name, color) in enumerate(_SWATCHES[:4]):
        ink = "3A2A00" if color == "E0A100" else "FFFFFF"
        cards.append(
            _color_shape(
                [(str(24 - index * 3), 3600), (name, 1600)],
                left + index * (card_w + gap),
                int(1.7 * inch),
                card_w,
                int(2.15 * inch),
                fill=color,
                text_color=ink,
            )
        )
    bars = []
    bar_colors = (
        ("North", 0.92, "E15A4A", "FFFFFF"),
        ("South", 0.66, "0E8A84", "FFFFFF"),
        ("East", 1.0, "E0A100", "3A2A00"),
        ("West", 0.5, "5B4BDB", "FFFFFF"),
        ("Lake", 0.78, "2E8B57", "FFFFFF"),
    )
    max_bar = int(12.2 * inch)
    for index, (name, fraction, color, ink) in enumerate(bar_colors):
        bars.append(
            _color_shape(
                [(name, 1400)],
                int(0.4 * inch),
                int((4.15 + index * 0.58) * inch),
                int(max_bar * fraction),
                int(0.46 * inch),
                fill=color,
                text_color=ink,
                align="l",
            )
        )
    slide1 = _slide(
        "14324F",
        [
            _color_shape(
                [("Color Studio", 4400)],
                int(0.4 * inch),
                int(0.28 * inch),
                int(12 * inch),
                int(0.7 * inch),
                text_color="FFFFFF",
                align="l",
                anchor="b",
            ),
            _color_shape(
                [("Flat color on a dark slide", 1800)],
                int(0.4 * inch),
                int(1.05 * inch),
                int(12 * inch),
                int(0.4 * inch),
                text_color="D6E4F0",
                align="l",
                anchor="t",
            ),
            *cards,
            *bars,
        ],
    )
    seasons = (
        ("Spring", "1F8A5B", "FFFFFF"),
        ("Summer", "E0A100", "3A2A00"),
        ("Autumn", "E15A4A", "FFFFFF"),
        ("Winter", "2F6FBF", "FFFFFF"),
    )
    panel_w = int(6.2 * inch)
    panel_h = int(3.2 * inch)
    origin_x = int(0.35 * inch)
    origin_y = int(0.35 * inch)
    panels = []
    for index, (name, color, ink) in enumerate(seasons):
        panels.append(
            _color_shape(
                [(name, 3200)],
                origin_x + (index % 2) * (panel_w + int(0.22 * inch)),
                origin_y + (index // 2) * (panel_h + int(0.22 * inch)),
                panel_w,
                panel_h,
                fill=color,
                text_color=ink,
            )
        )
    slide2 = _slide("F6F1E7", panels)
    types = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<Types xmlns="{CT}">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Override PartName="/ppt/presentation.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml"/>'
        "</Types>"
    )
    return _zip(
        [
            ("[Content_Types].xml", types),
            ("_rels/.rels", _rels([("rId1", "officeDocument", "ppt/presentation.xml", False)])),
            ("ppt/presentation.xml", presentation),
            ("ppt/_rels/presentation.xml.rels", _rels([
                ("rId1", "slide", "slides/slide1.xml", False),
                ("rId2", "slide", "slides/slide2.xml", False),
            ])),
            ("ppt/slides/slide1.xml", slide1),
            ("ppt/slides/slide2.xml", slide2),
        ]
    )


def _lerp(start, end, t):
    return tuple(_hex_byte(start[i] + (end[i] - start[i]) * t) for i in range(3))


def _hex_rgb(rgb):
    return "{:02X}{:02X}{:02X}".format(*rgb)


def build_colorful_xlsx():
    main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
    # Column gradients, light at the bottom of the sheet and dark on the
    # header row, where the name is drawn in white (gold uses dark text).
    families = (
        ("Coral", (255, 196, 186), (176, 42, 36)),
        ("Teal", (176, 230, 224), (8, 92, 88)),
        ("Gold", (255, 226, 150), (168, 104, 8)),
        ("Iris", (206, 198, 255), (58, 42, 168)),
        ("Fern", (186, 228, 186), (18, 96, 48)),
        ("Sky", (186, 214, 255), (20, 64, 140)),
    )
    steps = 12
    grid = []
    for row in range(steps):
        # Row 0 is the darkest step so the names sit on a strong color.
        t = 1 - row / (steps - 1)
        grid.append([(_lerp(light, dark, t), name if row == 0 else "") for name, light, dark in families])

    fonts = [
        '<font><sz val="11"/><color rgb="FF1A1A1A"/><name val="Calibri"/></font>',
        '<font><b/><sz val="12"/><color rgb="FFFFFFFF"/><name val="Calibri"/></font>',
        '<font><b/><sz val="12"/><color rgb="FF3A2A00"/><name val="Calibri"/></font>',
    ]
    fills = ['<fill><patternFill patternType="none"/></fill>']
    xfs = ['<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>']

    def style_for(rgb, font_id):
        fills.append(
            '<fill><patternFill patternType="solid">'
            f'<fgColor rgb="FF{_hex_rgb(rgb)}"/></patternFill></fill>'
        )
        xfs.append(
            f'<xf numFmtId="0" fontId="{font_id}" fillId="{len(fills) - 1}" '
            'borderId="0" xfId="0" applyFont="1" applyFill="1" applyAlignment="1">'
            '<alignment horizontal="center" vertical="center"/></xf>'
        )
        return len(xfs) - 1

    rows = []
    for row_index, row in enumerate(grid):
        cells = []
        for column, (rgb, label) in enumerate(row):
            # Gold's dark end is still warm; dark text keeps the name readable.
            font_id = 2 if row_index == 0 and column == 2 else (1 if row_index == 0 else 0)
            style = style_for(rgb, font_id)
            ref = f"{chr(ord('A') + column)}{row_index + 1}"
            if label:
                cells.append(
                    f'<c r="{ref}" s="{style}" t="inlineStr"><is><t>{_xml(label)}</t></is></c>'
                )
            else:
                cells.append(f'<c r="{ref}" s="{style}"/>')
        rows.append(f'<row r="{row_index + 1}" ht="24" customHeight="1">{"".join(cells)}</row>')
    palette = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<worksheet xmlns="{main}">'
        '<sheetFormatPr defaultRowHeight="24"/>'
        '<cols><col min="1" max="6" width="16" customWidth="1"/></cols>'
        f'<sheetData>{"".join(rows)}</sheetData></worksheet>'
    )
    season_cells = []
    for column, (name, color) in enumerate(
        (("Spring", "1F8A5B"), ("Summer", "E0A100"), ("Autumn", "E15A4A"), ("Winter", "2F6FBF"))
    ):
        rgb = tuple(int(color[i:i + 2], 16) for i in (0, 2, 4))
        font_id = 2 if color == "E0A100" else 1
        style = style_for(rgb, font_id)
        ref = f"{chr(ord('A') + column)}1"
        season_cells.append(
            f'<c r="{ref}" s="{style}" t="inlineStr"><is><t>{name}</t></is></c>'
        )
    seasons = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<worksheet xmlns="{main}">'
        '<sheetFormatPr defaultRowHeight="36"/>'
        '<cols><col min="1" max="4" width="18" customWidth="1"/></cols>'
        f'<sheetData><row r="1" ht="36" customHeight="1">{"".join(season_cells)}</row></sheetData>'
        "</worksheet>"
    )
    styles = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<styleSheet xmlns="{main}">'
        f'<fonts count="{len(fonts)}">{"".join(fonts)}</fonts>'
        f'<fills count="{len(fills)}">{"".join(fills)}</fills>'
        '<borders count="1"><border/></borders>'
        f'<cellXfs count="{len(xfs)}">{"".join(xfs)}</cellXfs>'
        "</styleSheet>"
    )
    workbook = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<workbook xmlns="{main}" xmlns:r="{NS_OFFICE}"><sheets>'
        '<sheet name="Color Studio" sheetId="1" r:id="rId1"/>'
        '<sheet name="Seasons" sheetId="2" r:id="rId2"/>'
        "</sheets></workbook>"
    )
    types = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<Types xmlns="{CT}">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
        "</Types>"
    )
    return _zip(
        [
            ("[Content_Types].xml", types),
            ("_rels/.rels", _rels([("rId1", "officeDocument", "xl/workbook.xml", False)])),
            ("xl/workbook.xml", workbook),
            ("xl/styles.xml", styles),
            ("xl/worksheets/sheet1.xml", palette),
            ("xl/worksheets/sheet2.xml", seasons),
            ("xl/_rels/workbook.xml.rels", _rels([
                ("rId1", "worksheet", "worksheets/sheet1.xml", False),
                ("rId2", "worksheet", "worksheets/sheet2.xml", False),
                ("rId3", "styles", "styles.xml", False),
            ])),
        ]
    )


SAMPLE_MARKDOWN = r"""---
title: not shown
---
# Garden guide

A **bold** start, some *italic* text, ***both***, ~~gone~~ and `inline code`.
Read the [plan](https://example.com/plan) or jump to [watering](#watering).
Plain links such as https://example.com/seeds work too.

## Tools

- Spade
- Rake
  - Wide
    - Wooden
  - Narrow
- [x] Gloves bought
- [ ] Boots bought

3. Dig
4. Plant
5. Water

## Plant list

| Plant   | Sun  | Price |
|:--------|:----:|------:|
| Tomato  | full | 2.50  |
| Lettuce | part | 1.20  |
| **Mint** | any | 3.00  |

> Water in the morning.
>
> > Never at noon.

```dart
void water(Plant plant) {
  if (plant.isDry) plant.drink();
}
```

***

Watering
--------

Line one\
line two with \*stars\* & an &amp; entity.<br>Line three.

![A watering can](can.png)

<div>Text inside <b>HTML</b> stays.</div>

[seed shop]: https://example.com/shop
Visit the [seed shop] today.
"""


def build_sample_csv():
    rows = ["Region,Product,Units,Revenue,Note"]
    regions = ["North", "South", "East", "West"]
    products = ["Lantern", "Compass", "Tent"]
    for index in range(24):
        region = regions[index % 4]
        product = products[index % 3]
        units = 10 + index * 7
        note = '"Late, but ""fine"""' if index == 2 else '"Two\nlines"' if index == 4 else ""
        rows.append(f"{region},{product},{units},{units * 12.5:.2f},{note}")
    return "\r\n".join(rows) + "\r\n"


def build_sample_text():
    paragraphs = ["Meadow notes", "============", ""]
    for day in range(1, 41):
        paragraphs += [
            f"Day {day}",
            f"The meadow was quiet on day {day}. A heron stood by the water until noon, "
            "and the wind came from the hills in the afternoon.",
            "    indented line kept as written",
            "",
        ]
    return "\n".join(paragraphs)


C = "http://schemas.openxmlformats.org/drawingml/2006/chart"
SHEET = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
XML = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
INCH = 914400

_THEME = (
    f'{XML}<a:theme xmlns:a="{A}" name="Harbor"><a:themeElements><a:clrScheme name="Harbor">'
    + "".join(
        f'<a:{slot}><a:srgbClr val="{value}"/></a:{slot}>'
        for slot, value in (
            ("dk1", "1B2A41"), ("lt1", "FFFFFF"), ("dk2", "14324F"), ("lt2", "F6F1E7"),
            ("accent1", "0E8A84"), ("accent2", "E15A4A"), ("accent3", "E0A100"),
            ("accent4", "5B4BDB"), ("accent5", "2E8B57"), ("accent6", "2F6FBF"),
            ("hlink", "2F6FBF"), ("folHlink", "5B4BDB"),
        )
    )
    + '</a:clrScheme><a:fontScheme name="Harbor"><a:majorFont><a:latin typeface="Arial"/></a:majorFont>'
    '<a:minorFont><a:latin typeface="Arial"/></a:minorFont></a:fontScheme></a:themeElements></a:theme>'
)


def _types(defaults, overrides):
    return (
        f'{XML}<Types xmlns="{CT}">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        + "".join(f'<Default Extension="{e}" ContentType="{t}"/>' for e, t in defaults)
        + "".join(f'<Override PartName="{p}" ContentType="application/vnd.openxmlformats-officedocument.{t}+xml"/>'
                  for p, t in overrides)
        + "</Types>"
    )


def _chart_cache(kind, values, ref):
    points = "".join(f'<c:pt idx="{i}"><c:v>{_xml(str(v))}</c:v></c:pt>' for i, v in enumerate(values))
    return (f"<c:{kind}Ref><c:f>{ref}</c:f><c:{kind}Cache><c:ptCount val=\"{len(values)}\"/>{points}"
            f"</c:{kind}Cache></c:{kind}Ref>")


def _chart_series(index, name, values, categories, color=None, extra="", cached=True, column="B"):
    last = len(categories) + 1
    if cached:
        tx = _chart_cache("str", [name], f"Sales!${column}$1")
        cat = _chart_cache("str", categories, f"Sales!$A$2:$A${last}")
        val = _chart_cache("num", values, f"Sales!${column}$2:${column}${last}")
    else:
        tx = f"<c:strRef><c:f>Sales!${column}$1</c:f></c:strRef>"
        cat = f"<c:strRef><c:f>Sales!$A$2:$A${last}</c:f></c:strRef>"
        val = f"<c:numRef><c:f>Sales!${column}$2:${column}${last}</c:f></c:numRef>"
    fill = f'<a:solidFill><a:schemeClr val="{color}"/></a:solidFill>' if color else ""
    shape = f"<c:spPr>{fill}<a:ln w=\"28575\">{fill}</a:ln></c:spPr>" if color else ""
    return (f'<c:ser><c:idx val="{index}"/><c:order val="{index}"/><c:tx>{tx}</c:tx>{shape}{extra}'
            f"<c:cat>{cat}</c:cat><c:val>{val}</c:val></c:ser>")


def _chart(title, plots, axes=True, legend="b"):
    ids = '<c:axId val="11"/><c:axId val="12"/>'
    axis = (
        '<c:catAx><c:axId val="11"/><c:scaling><c:orientation val="minMax"/></c:scaling>'
        '<c:delete val="0"/><c:axPos val="b"/><c:crossAx val="12"/></c:catAx>'
        '<c:valAx><c:axId val="12"/><c:scaling><c:orientation val="minMax"/></c:scaling>'
        '<c:delete val="0"/><c:axPos val="l"/><c:majorGridlines/><c:crossAx val="11"/></c:valAx>'
    ) if axes else ""
    heading = (f'<c:title><c:tx><c:rich><a:bodyPr/><a:p><a:r><a:t>{_xml(title)}</a:t></a:r></a:p>'
               "</c:rich></c:tx></c:title>")
    return (
        f'{XML}<c:chartSpace xmlns:c="{C}" xmlns:a="{A}" xmlns:r="{NS_OFFICE}"><c:chart>{heading}'
        f'<c:plotArea><c:layout/>{plots.replace("@ids", ids if axes else "")}{axis}</c:plotArea>'
        f'<c:legend><c:legendPos val="{legend}"/></c:legend><c:plotVisOnly val="1"/></c:chart></c:chartSpace>'
    )


_QUARTERS = ["Q1", "Q2", "Q3", "Q4"]
_BADGE_SVG = (
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">'
    '<defs><linearGradient id="sea" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#0E8A84"/>'
    '<stop offset="1" stop-color="#2F6FBF"/></linearGradient></defs>'
    '<circle cx="50" cy="50" r="48" fill="url(#sea)"/>'
    '<path d="M50 18 L78 66 H22 Z" fill="#FFFFFF"/>'
    '<path d="M18 76 q8 -8 16 0 t16 0 t16 0 t16 0" fill="none" stroke="#E0A100" stroke-width="5"/></svg>'
)


def _sp(name, prst, x, y, cx, cy, fill="", line="", text="", body='anchor="ctr"', effect="",
        adjust="", xfrm="", size=1400, color="lt1", paragraphs=None, hidden=""):
    """A slide shape with its place in inches."""
    if paragraphs is None:
        paragraphs = (
            f'<a:p><a:pPr algn="ctr"/><a:r><a:rPr sz="{size}" b="1"><a:solidFill><a:schemeClr val="{color}"/>'
            f"</a:solidFill></a:rPr><a:t>{_xml(text)}</a:t></a:r></a:p>"
        ) if text else "<a:p/>"
    return (
        f'<p:sp><p:nvSpPr><p:cNvPr id="9" name="{name}"{hidden}/><p:cNvSpPr/><p:nvPr/></p:nvSpPr><p:spPr>'
        f'<a:xfrm{xfrm}><a:off x="{int(x * INCH)}" y="{int(y * INCH)}"/>'
        f'<a:ext cx="{int(cx * INCH)}" cy="{int(cy * INCH)}"/></a:xfrm>'
        f'<a:prstGeom prst="{prst}"><a:avLst>{adjust}</a:avLst></a:prstGeom>{fill}{line}{effect}</p:spPr>'
        f"<p:txBody><a:bodyPr {body}/><a:lstStyle/>{paragraphs}</p:txBody></p:sp>"
    )


def _scheme(name, change=""):
    return f'<a:solidFill><a:schemeClr val="{name}">{change}</a:schemeClr></a:solidFill>'


def _placeholder(kind, paragraphs, index=None):
    idx = f' idx="{index}"' if index is not None else ""
    return (
        f'<p:sp><p:nvSpPr><p:cNvPr id="2" name="{kind}"/><p:cNvSpPr/><p:nvPr><p:ph type="{kind}"{idx}/></p:nvPr>'
        f"</p:nvSpPr><p:spPr/><p:txBody><a:bodyPr/><a:lstStyle/>{paragraphs}</p:txBody></p:sp>"
    )


def _title(text):
    return _placeholder("title", f"<a:p><a:r><a:rPr/><a:t>{_xml(text)}</a:t></a:r></a:p>")


def _frame(x, y, cx, cy, uri, content):
    return (
        '<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id="7" name="Frame"/><p:cNvGraphicFramePr/><p:nvPr/>'
        f'</p:nvGraphicFramePr><p:xfrm><a:off x="{int(x * INCH)}" y="{int(y * INCH)}"/>'
        f'<a:ext cx="{int(cx * INCH)}" cy="{int(cy * INCH)}"/></p:xfrm><a:graphic>'
        f'<a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/{uri}">{content}</a:graphicData>'
        "</a:graphic></p:graphicFrame>"
    )


def _tree(kind, shapes, background="", after="", attributes=""):
    return (
        f'{XML}<p:{kind} xmlns:p="{P}" xmlns:a="{A}" xmlns:r="{NS_OFFICE}"{attributes}><p:cSld>{background}<p:spTree>'
        '<p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>'
        + "".join(shapes) + f"</p:spTree></p:cSld>{after}</p:{kind}>"
    )


def build_features_pptx():
    """Slides that use the theme, charts, shapes, tables, bullets and diagrams."""
    master = _tree(
        "sldMaster",
        [
            _sp("Band", "rect", 0, 0, 13.334, 0.28, fill=_scheme("accent1")),
            '<p:sp><p:nvSpPr><p:cNvPr id="2" name="Title"/><p:cNvSpPr/><p:nvPr><p:ph type="title"/></p:nvPr></p:nvSpPr>'
            f'<p:spPr><a:xfrm><a:off x="{int(0.6 * INCH)}" y="{int(0.45 * INCH)}"/><a:ext cx="{int(12.1 * INCH)}" cy="{int(0.9 * INCH)}"/>'
            '</a:xfrm></p:spPr><p:txBody><a:bodyPr anchor="ctr"><a:normAutofit/></a:bodyPr><a:lstStyle/><a:p/></p:txBody></p:sp>',
            '<p:sp><p:nvSpPr><p:cNvPr id="3" name="Body"/><p:cNvSpPr/><p:nvPr><p:ph type="body" idx="1"/></p:nvPr></p:nvSpPr>'
            f'<p:spPr><a:xfrm><a:off x="{int(0.6 * INCH)}" y="{int(1.6 * INCH)}"/><a:ext cx="{int(5.9 * INCH)}" cy="{int(5.2 * INCH)}"/>'
            "</a:xfrm></p:spPr><p:txBody><a:bodyPr/><a:lstStyle/><a:p/></p:txBody></p:sp>",
        ],
        background=f'<p:bg><p:bgPr>{_scheme("bg1")}</p:bgPr></p:bg>',
        after=(
            '<p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2" accent3="accent3" '
            'accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/>'
            f'<p:txStyles><p:titleStyle><a:lvl1pPr algn="l"><a:defRPr sz="3200" b="1">{_scheme("tx2")}'
            '<a:latin typeface="+mj-lt"/></a:defRPr></a:lvl1pPr></p:titleStyle><p:bodyStyle>'
            f'<a:lvl1pPr marL="342900" indent="-342900"><a:spcBef><a:spcPts val="600"/></a:spcBef><a:buClr><a:schemeClr val="accent2"/></a:buClr>'
            f'<a:buChar char="•"/><a:defRPr sz="2000">{_scheme("tx1")}<a:latin typeface="+mn-lt"/></a:defRPr></a:lvl1pPr>'
            f'<a:lvl2pPr marL="742950" indent="-285750"><a:buFont typeface="Wingdings"/><a:buChar char="§"/><a:defRPr sz="1600">{_scheme("tx1")}</a:defRPr></a:lvl2pPr>'
            "</p:bodyStyle><p:otherStyle/></p:txStyles>"
        ),
    )
    layout = _tree("sldLayout", [], after="<p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr>")

    def bullet(text, level=0, properties="", run=""):
        lvl = f' lvl="{level}"' if level else ""
        return f"<a:p><a:pPr{lvl}>{properties}</a:pPr><a:r><a:rPr {run}/><a:t>{_xml(text)}</a:t></a:r></a:p>"

    numbered = '<a:buFont typeface="+mj-lt"/><a:buAutoNum type="{}"/>'
    text_slide = _tree("sld", [
        _title("Text, lists and links"),
        _placeholder("body", "".join([
            bullet("Theme fonts and colors"),
            bullet("Second level with a square", 1),
            bullet("First step", 0, numbered.format("arabicPeriod")),
            bullet("Second step", 0, numbered.format("arabicPeriod")),
            bullet("Letters in brackets", 1, numbered.format("alphaLcParenR")),
            bullet("Roman numbers", 1, numbered.format("romanUcPeriod")),
            bullet("No bullet here", 0, "<a:buNone/>", 'i="1"'),
            "<a:p><a:pPr><a:buNone/></a:pPr>"
            '<a:r><a:rPr u="sng"/><a:t>Underlined</a:t></a:r><a:r><a:rPr/><a:t>, </a:t></a:r>'
            '<a:r><a:rPr strike="sngStrike"/><a:t>struck</a:t></a:r><a:r><a:rPr/><a:t>, H</a:t></a:r>'
            '<a:r><a:rPr baseline="-25000"/><a:t>2</a:t></a:r><a:r><a:rPr/><a:t>O, x</a:t></a:r>'
            '<a:r><a:rPr baseline="30000"/><a:t>2</a:t></a:r><a:r><a:rPr/><a:t>, </a:t></a:r>'
            '<a:r><a:rPr><a:highlight><a:srgbClr val="FFE08A"/></a:highlight></a:rPr><a:t>marked</a:t></a:r></a:p>',
            '<a:p><a:pPr><a:buNone/></a:pPr><a:r><a:rPr><a:hlinkClick r:id="rIdWeb"/></a:rPr><a:t>Open the website</a:t></a:r></a:p>',
        ]), 1),
        _sp("Panel", "roundRect", 7, 1.7, 5.6, 2.3, text="Next: charts",
            fill='<a:gradFill><a:gsLst><a:gs pos="0"><a:schemeClr val="accent1"/></a:gs><a:gs pos="100000">'
                 '<a:schemeClr val="accent6"/></a:gs></a:gsLst><a:lin ang="2700000"/></a:gradFill>',
            effect='<a:effectLst><a:outerShdw blurRad="76200" dist="38100" dir="5400000"><a:srgbClr val="000000">'
                   '<a:alpha val="35000"/></a:srgbClr></a:outerShdw></a:effectLst>', size=2400)
        .replace('name="Panel"/>', 'name="Panel"><a:hlinkClick r:id="rIdNext"/></p:cNvPr>'),
        _sp("Side", "rect", 7, 4.3, 0.9, 2.4, fill=_scheme("accent2"), text="Sideways", body='anchor="ctr" vert="vert270"'),
        _sp("Spacing", "rect", 8.2, 4.3, 4.4, 2.4, fill=_scheme("bg2"),
            line='<a:ln w="19050"><a:solidFill><a:schemeClr val="accent3"/></a:solidFill><a:prstDash val="dash"/></a:ln>',
            body='anchor="t" lIns="182880" tIns="91440"',
            paragraphs='<a:p><a:pPr algn="r"><a:lnSpc><a:spcPct val="150000"/></a:lnSpc><a:spcAft><a:spcPts val="900"/></a:spcAft></a:pPr>'
                       f'<a:r><a:rPr sz="1600" cap="all" spc="200">{_scheme("accent4")}</a:rPr><a:t>Wide capitals</a:t></a:r></a:p>'
                       '<a:p><a:pPr algn="just"><a:lnSpc><a:spcPts val="2400"/></a:lnSpc></a:pPr>'
                       f'<a:r><a:rPr sz="1400">{_scheme("tx1")}</a:rPr><a:t>Exact line spacing, justified over more than one line of text.</a:t></a:r></a:p>'
                       f'<a:p><a:pPr rtl="1"/><a:r><a:rPr sz="1600">{_scheme("tx1")}</a:rPr><a:t>مرحبا</a:t></a:r></a:p>'),
        _sp("Secret", "rect", 0, 0, 1, 1, text="Hidden shape", hidden=' hidden="1"'),
    ])

    chart_slide = _tree("sld", [
        _title("Charts"),
        _frame(0.5, 1.5, 6.1, 2.75, "chart", f'<c:chart xmlns:c="{C}" r:id="rIdC1"/>'),
        _frame(6.8, 1.5, 6.1, 2.75, "chart", f'<c:chart xmlns:c="{C}" r:id="rIdC2"/>'),
        _frame(0.5, 4.45, 6.1, 2.75, "chart", f'<c:chart xmlns:c="{C}" r:id="rIdC3"/>'),
        _frame(6.8, 4.45, 6.1, 2.75, "chart", f'<c:chart xmlns:c="{C}" r:id="rIdC4"/>'),
    ])

    accents = ["accent1", "accent2", "accent3", "accent4", "accent5", "accent6"]
    names = ["ellipse", "triangle", "diamond", "hexagon", "star5", "rightArrow", "chevron", "cloud",
             "heart", "cube", "can", "donut", "wedgeRoundRectCallout", "lightningBolt", "sun", "flowChartDocument"]
    shapes = [
        _sp(name, name, 0.6 + (i % 8) * 1.55, 1.6 + (i // 8) * 1.5, 1.3, 1.1,
            fill=_scheme(accents[i % 6], '<a:lumMod val="85000"/>' if i >= 8 else ""),
            line=f'<a:ln w="12700">{_scheme("tx1")}</a:ln>')
        for i, name in enumerate(names)
    ]
    connector = (
        '<p:cxnSp><p:nvCxnSpPr><p:cNvPr id="5" name="Arrow"/><p:cNvCxnSpPr/><p:nvPr/></p:nvCxnSpPr><p:spPr>'
        f'<a:xfrm><a:off x="{int(4.4 * INCH)}" y="{int(5.6 * INCH)}"/><a:ext cx="{int(1.5 * INCH)}" cy="{int(0.6 * INCH)}"/></a:xfrm>'
        f'<a:prstGeom prst="bentConnector3"/><a:ln w="28575">{_scheme("accent2")}<a:headEnd type="oval"/><a:tailEnd type="triangle"/></a:ln></p:spPr></p:cxnSp>'
    )
    custom = _sp("Wave", "rect", 6.2, 5.0, 2, 1.6, fill=_scheme("accent6")).replace(
        '<a:prstGeom prst="rect"><a:avLst></a:avLst></a:prstGeom>',
        '<a:custGeom><a:pathLst><a:path w="100" h="100"><a:moveTo><a:pt x="0" y="40"/></a:moveTo>'
        '<a:cubicBezTo><a:pt x="30" y="0"/><a:pt x="60" y="90"/><a:pt x="100" y="40"/></a:cubicBezTo>'
        '<a:lnTo><a:pt x="100" y="100"/></a:lnTo><a:lnTo><a:pt x="0" y="100"/></a:lnTo><a:close/></a:path></a:pathLst></a:custGeom>')
    group = (
        '<p:grpSp><p:nvGrpSpPr><p:cNvPr id="6" name="Group"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr>'
        f'<a:xfrm rot="900000" flipH="1"><a:off x="{int(0.8 * INCH)}" y="{int(5 * INCH)}"/><a:ext cx="{3 * INCH}" cy="{int(1.5 * INCH)}"/>'
        f'<a:chOff x="0" y="0"/><a:chExt cx="{6 * INCH}" cy="{3 * INCH}"/></a:xfrm></p:grpSpPr>'
        + _sp("Left", "rect", 0, 0, 2.8, 3, fill=_scheme("accent4"), text="In", size=1800)
        + _sp("Right", "ellipse", 3.2, 0, 2.8, 3, fill=_scheme("accent5"), text="Group", size=1800)
        + "</p:grpSp>"
    )
    picture = (
        '<p:pic><p:nvPicPr><p:cNvPr id="8" name="Badge"/><p:cNvPicPr/><p:nvPr/></p:nvPicPr>'
        '<p:blipFill><a:blip r:embed="rIdPng"><a:extLst><a:ext uri="svg"><asvg:svgBlip '
        'xmlns:asvg="http://schemas.microsoft.com/office/drawing/2016/SVG/main" r:embed="rIdSvg"/></a:ext></a:extLst></a:blip>'
        '<a:srcRect/><a:stretch><a:fillRect/></a:stretch></p:blipFill><p:spPr><a:xfrm>'
        f'<a:off x="{int(8.6 * INCH)}" y="{int(5 * INCH)}"/><a:ext cx="{int(1.7 * INCH)}" cy="{int(1.7 * INCH)}"/></a:xfrm>'
        '<a:prstGeom prst="rect"/></p:spPr></p:pic>'
    )
    vector = picture.replace("rIdPng", "rIdOnlySvg").replace(str(int(8.6 * INCH)), str(int(10.7 * INCH)))
    shape_slide = _tree("sld", [_title("Shapes, groups and pictures"), *shapes, group, connector, custom, picture, vector])

    def cell(text, attributes="", properties=""):
        return (f"<a:tc{attributes}><a:txBody><a:bodyPr/><a:p><a:r><a:rPr sz=\"1600\"/><a:t>{_xml(text)}</a:t></a:r></a:p></a:txBody>"
                f"<a:tcPr{properties}</a:tc>")

    plain = "/>"
    rows = [
        [cell("Port", "", plain), cell("Boats", "", plain), cell("Cargo", "", plain)],
        [cell("North", "", plain), cell("24", "", plain), cell("310 t", "", plain)],
        [cell("South", "", plain), cell("Closed for repairs", ' gridSpan="2"', ' anchor="ctr">' + _scheme("accent3") + "</a:tcPr>"), cell("", ' hMerge="1"', plain)],
        [cell("East", "", plain), cell("17", "", plain),
         cell("205 t", "", f'><a:lnB w="38100">{_scheme("accent2")}</a:lnB></a:tcPr>')],
    ]
    table_xml = (
        '<a:tbl><a:tblPr firstRow="1" bandRow="1"><a:tableStyleId>{5C22544A-7EE6-4342-B048-85BDC9FD1C3A}</a:tableStyleId></a:tblPr>'
        "<a:tblGrid>" + f'<a:gridCol w="{2 * INCH}"/>' * 3 + "</a:tblGrid>"
        + "".join(f'<a:tr h="{int(0.6 * INCH)}">{"".join(row)}</a:tr>' for row in rows) + "</a:tbl>"
    )
    dgm = "http://schemas.openxmlformats.org/drawingml/2006/diagram"
    dsp = "http://schemas.microsoft.com/office/drawing/2008/diagram"
    table_slide = _tree("sld", [
        _title("Tables and diagrams"),
        _frame(0.6, 1.7, 6, 2.4, "table", table_xml),
        _frame(7, 1.7, 5.6, 4.6, "diagram", f'<dgm:relIds xmlns:dgm="{dgm}" r:dm="rIdData" r:lo="x" r:qs="x" r:cs="x"/>'),
    ], background=f'<p:bg><p:bgRef idx="1001"><a:schemeClr val="bg2"/></p:bgRef></p:bg>')
    steps = []
    for i, (label, color) in enumerate((("Plan", "accent1"), ("Build", "accent4"), ("Sail", "accent2"))):
        steps.append(
            f'<dsp:sp><dsp:nvSpPr><dsp:cNvPr id="0" name=""/><dsp:cNvSpPr/></dsp:nvSpPr><dsp:spPr><a:xfrm>'
            f'<a:off x="{int(i * 0.9 * INCH)}" y="{int(i * 1.55 * INCH)}"/><a:ext cx="{int(3.6 * INCH)}" cy="{int(1.3 * INCH)}"/></a:xfrm>'
            f'<a:prstGeom prst="roundRect"/>{_scheme(color)}</dsp:spPr><dsp:style><a:fontRef idx="minor"><a:schemeClr val="lt1"/></a:fontRef></dsp:style>'
            f'<dsp:txBody><a:bodyPr anchor="ctr"/><a:p><a:pPr algn="ctr"/><a:r><a:rPr sz="2400"/><a:t>{label}</a:t></a:r></a:p></dsp:txBody></dsp:sp>'
        )
    drawing = f'{XML}<dsp:drawing xmlns:dsp="{dsp}" xmlns:a="{A}"><dsp:spTree>{"".join(steps)}</dsp:spTree></dsp:drawing>'
    data = (f'{XML}<dgm:dataModel xmlns:dgm="{dgm}" xmlns:a="{A}"><a:extLst><a:ext uri="x"><dsp:dataModelExt '
            f'xmlns:dsp="{dsp}" relId="rIdDrawing"/></a:ext></a:extLst></dgm:dataModel>')

    marker = '<c:marker><c:symbol val="circle"/></c:marker>'
    labels = '<c:dLbls><c:showVal val="1"/></c:dLbls>'
    charts = [
        _chart("Boats per quarter", '<c:barChart><c:barDir val="col"/><c:grouping val="clustered"/>'
               + _chart_series(0, "North", [12, 19, 24, 15], _QUARTERS, "accent1", labels)
               + _chart_series(1, "South", [8, 14, 17, 9], _QUARTERS, "accent2") + "<c:gapWidth val=\"80\"/>@ids</c:barChart>"),
        _chart("Cargo", "<c:lineChart><c:grouping val=\"standard\"/>"
               + _chart_series(0, "Import", [210, 260, 305, 240], _QUARTERS, "accent6", marker)
               + _chart_series(1, "Export", [180, 190, 280, 265], _QUARTERS, "accent3", marker + "<c:smooth val=\"1\"/>") + "@ids</c:lineChart>"),
        _chart("Share by port", "<c:doughnutChart>"
               + _chart_series(0, "Share", [45, 25, 20, 10], ["North", "South", "East", "West"], None,
                               '<c:dLbls><c:showPercent val="1"/></c:dLbls>') + '<c:holeSize val="55"/></c:doughnutChart>', axes=False, legend="r"),
        _chart("Tonnage", '<c:barChart><c:barDir val="bar"/><c:grouping val="stacked"/>'
               + _chart_series(0, "Dry", [40, 55, 60, 48], _QUARTERS, "accent4")
               + _chart_series(1, "Liquid", [30, 25, 42, 38], _QUARTERS, "accent5") + '<c:overlap val="100"/>@ids</c:barChart>'),
    ]
    slides = [
        (text_slide, [("rIdWeb", "hyperlink", "https://example.com/harbor", True), ("rIdNext", "slide", "slide2.xml", False)]),
        (chart_slide, [(f"rIdC{i}", "chart", f"../charts/chart{i}.xml", False) for i in range(1, 5)]),
        (shape_slide, [("rIdPng", "image", "../media/bands.png", False), ("rIdSvg", "image", "../media/badge.svg", False),
                       ("rIdOnlySvg", "image", "../media/badge.svg", False)]),
        (table_slide, [("rIdData", "diagramData", "../diagrams/data1.xml", False), ("rIdDrawing", "diagramDrawing", "../diagrams/drawing1.xml", False)]),
    ]
    presentation = (
        f'{XML}<p:presentation xmlns:p="{P}" xmlns:r="{NS_OFFICE}" xmlns:a="{A}">'
        '<p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rIdM"/></p:sldMasterIdLst><p:sldIdLst>'
        + "".join(f'<p:sldId id="{256 + i}" r:id="rId{i + 1}"/>' for i in range(len(slides)))
        + f'</p:sldIdLst><p:sldSz cx="12192000" cy="6858000"/></p:presentation>'
    )
    parts = [
        ("[Content_Types].xml", _types(
            [("png", "image/png"), ("svg", "image/svg+xml")],
            [("/ppt/presentation.xml", "presentationml.presentation.main"), ("/ppt/slideMasters/slideMaster1.xml", "presentationml.slideMaster"),
             ("/ppt/slideLayouts/slideLayout1.xml", "presentationml.slideLayout"), ("/ppt/theme/theme1.xml", "theme")]
            + [(f"/ppt/slides/slide{i + 1}.xml", "presentationml.slide") for i in range(len(slides))]
            + [(f"/ppt/charts/chart{i}.xml", "drawingml.chart") for i in range(1, 5)])),
        ("_rels/.rels", _rels([("rId1", "officeDocument", "ppt/presentation.xml", False)])),
        ("ppt/presentation.xml", presentation),
        ("ppt/_rels/presentation.xml.rels", _rels(
            [("rIdM", "slideMaster", "slideMasters/slideMaster1.xml", False)]
            + [(f"rId{i + 1}", "slide", f"slides/slide{i + 1}.xml", False) for i in range(len(slides))])),
        ("ppt/theme/theme1.xml", _THEME),
        ("ppt/slideMasters/slideMaster1.xml", master),
        ("ppt/slideMasters/_rels/slideMaster1.xml.rels", _rels([("rId1", "theme", "../theme/theme1.xml", False), ("rId2", "slideLayout", "../slideLayouts/slideLayout1.xml", False)])),
        ("ppt/slideLayouts/slideLayout1.xml", layout),
        ("ppt/slideLayouts/_rels/slideLayout1.xml.rels", _rels([("rId1", "slideMaster", "../slideMasters/slideMaster1.xml", False)])),
    ]
    for i, (slide, rels) in enumerate(slides, 1):
        parts.append((f"ppt/slides/slide{i}.xml", slide))
        parts.append((f"ppt/slides/_rels/slide{i}.xml.rels", _rels([("rIdL", "slideLayout", "../slideLayouts/slideLayout1.xml", False), *rels])))
    parts += [(f"ppt/charts/chart{i}.xml", chart) for i, chart in enumerate(charts, 1)]
    parts += [("ppt/diagrams/data1.xml", data), ("ppt/diagrams/drawing1.xml", drawing),
              ("ppt/media/bands.png", _bands_png()), ("ppt/media/badge.svg", _BADGE_SVG)]
    return _zip(parts)


def build_features_xlsx():
    """Sheets with charts, conditional formats, a table, notes and frozen panes."""
    x14 = "http://schemas.microsoft.com/office/spreadsheetml/2009/9/main"
    xm = "http://schemas.microsoft.com/office/excel/2006/main"
    months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug"]
    north = [12, 19, 24, 15, 22, 30, 28, 17]
    south = [8, 14, 9, 21, 18, 12, 26, 20]
    change = [0.12, -0.05, 0.2, -0.18, 0.08, 0.15, -0.02, 0.04]

    def text(ref, value, style=0):
        return f'<c r="{ref}" s="{style}" t="inlineStr"><is><t>{_xml(value)}</t></is></c>'

    def number(ref, value, style=0):
        return f'<c r="{ref}" s="{style}"><v>{value}</v></c>'

    def sheet(body, before="", after=""):
        return (f'{XML}<worksheet xmlns="{SHEET}" xmlns:r="{NS_OFFICE}" xmlns:x14="{x14}" xmlns:xm="{xm}">'
                f"{before}<sheetData>{body}</sheetData>{after}</worksheet>")

    rows = ['<row r="1">' + "".join(text(f"{c}1", v) for c, v in zip("ABCDE", ("Month", "North", "South", "Change", "Trend"))) + "</row>"]
    for i, month in enumerate(months):
        r = i + 2
        rows.append(f'<row r="{r}">{text(f"A{r}", month)}{number(f"B{r}", north[i])}{number(f"C{r}", south[i])}{number(f"D{r}", change[i], 2)}</row>')
    sales = sheet(
        "".join(rows),
        before='<sheetViews><sheetView showGridLines="0" workbookViewId="0"><pane xSplit="1" ySplit="1" topLeftCell="B2" state="frozen"/></sheetView></sheetViews>'
               '<cols><col min="1" max="1" width="12" customWidth="1"/><col min="5" max="5" width="18" customWidth="1"/></cols>',
        after=(
            '<conditionalFormatting sqref="B2:B9"><cfRule type="dataBar" priority="1"><dataBar><cfvo type="num" val="0"/><cfvo type="max"/><color rgb="FF63BEB7"/></dataBar></cfRule></conditionalFormatting>'
            '<conditionalFormatting sqref="C2:C9"><cfRule type="colorScale" priority="2"><colorScale><cfvo type="min"/><cfvo type="max"/><color rgb="FFFFFFFF"/><color rgb="FFE0A100"/></colorScale></cfRule></conditionalFormatting>'
            '<conditionalFormatting sqref="D2:D9"><cfRule type="iconSet" priority="3"><iconSet iconSet="3Arrows"><cfvo type="percent" val="0"/><cfvo type="num" val="0"/><cfvo type="num" val="0.1"/></iconSet></cfRule></conditionalFormatting>'
            '<conditionalFormatting sqref="A2:A9"><cfRule type="expression" priority="4" dxfId="0"><formula>$D2&lt;0</formula></cfRule></conditionalFormatting>'
            '<drawing r:id="rIdDrawing"/><legacyDrawing r:id="rIdVml"/><tableParts count="1"><tablePart r:id="rIdTable"/></tableParts>'
            '<extLst><ext uri="{05C60535-1F16-4fd2-B633-F4F36F0B64E0}"><x14:sparklineGroups>'
            + "".join(
                f'<x14:sparklineGroup{kind} negative="1" markers="1"><x14:colorSeries rgb="FF2F6FBF"/><x14:colorNegative rgb="FFE15A4A"/><x14:sparklines>'
                f"<x14:sparkline><xm:f>Sales!{source}</xm:f><xm:sqref>E{row}</xm:sqref></x14:sparkline></x14:sparklines></x14:sparklineGroup>"
                for kind, source, row in (("", "B2:B9", 2), (' type="column"', "C2:C9", 3), (' type="stacked"', "D2:D9", 4)))
            + "</x14:sparklineGroups></ext></extLst>"
        ),
    )
    table_part = (
        f'{XML}<table xmlns="{SHEET}" id="1" name="Sales" displayName="Sales" ref="A1:E9"><autoFilter ref="A1:E9"/><tableColumns count="5">'
        + "".join(f'<tableColumn id="{i}" name="{n}"/>' for i, n in enumerate(("Month", "North", "South", "Change", "Trend"), 1))
        + '</tableColumns><tableStyleInfo name="TableStyleMedium2" showRowStripes="1"/></table>'
    )
    comments = (f'{XML}<comments xmlns="{SHEET}"><authors><author>Office</author></authors><commentList>'
                '<comment ref="B7" authorId="0"><text><r><t>Best month for the north port.</t></r></text></comment></commentList></comments>')
    xdr = "http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing"

    def anchor(x1, y1, x2, y2, content):
        def corner(name, column, row):
            return f"<xdr:{name}><xdr:col>{column}</xdr:col><xdr:colOff>0</xdr:colOff><xdr:row>{row}</xdr:row><xdr:rowOff>0</xdr:rowOff></xdr:{name}>"
        return f'<xdr:twoCellAnchor>{corner("from", x1, y1)}{corner("to", x2, y2)}{content}<xdr:clientData/></xdr:twoCellAnchor>'

    chart_frame = (
        '<xdr:graphicFrame macro=""><xdr:nvGraphicFramePr><xdr:cNvPr id="2" name="Chart"/><xdr:cNvGraphicFramePr/></xdr:nvGraphicFramePr>'
        '<xdr:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/></xdr:xfrm><a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/chart">'
        f'<c:chart xmlns:c="{C}" r:id="rIdChart"/></a:graphicData></a:graphic></xdr:graphicFrame>'
    )
    callout = (
        '<xdr:sp macro="" textlink=""><xdr:nvSpPr><xdr:cNvPr id="3" name="Callout"/><xdr:cNvSpPr/></xdr:nvSpPr><xdr:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/></a:xfrm>'
        f'<a:prstGeom prst="roundRect"/>{_scheme("accent4")}</xdr:spPr><xdr:txBody><a:bodyPr anchor="ctr"/><a:p><a:pPr algn="ctr"/><a:r><a:rPr sz="1400" b="1">{_scheme("lt1")}</a:rPr><a:t>Chart from the cells</a:t></a:r></a:p></xdr:txBody></xdr:sp>'
    )
    badge = (
        '<xdr:pic><xdr:nvPicPr><xdr:cNvPr id="4" name="Badge"/><xdr:cNvPicPr/></xdr:nvPicPr><xdr:blipFill><a:blip r:embed="rIdBadge"/><a:stretch/></xdr:blipFill>'
        '<xdr:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/></a:xfrm><a:prstGeom prst="rect"/></xdr:spPr></xdr:pic>'
    )
    picture = (
        "<xdr:oneCellAnchor><xdr:from><xdr:col>1</xdr:col><xdr:colOff>0</xdr:colOff><xdr:row>11</xdr:row><xdr:rowOff>0</xdr:rowOff></xdr:from>"
        f'<xdr:ext cx="{INCH}" cy="{INCH}"/>{badge}<xdr:clientData/></xdr:oneCellAnchor>'
    )
    group = (
        '<xdr:grpSp><xdr:nvGrpSpPr><xdr:cNvPr id="5" name="Group"/><xdr:cNvGrpSpPr/></xdr:nvGrpSpPr><xdr:grpSpPr><a:xfrm>'
        f'<a:off x="0" y="0"/><a:ext cx="{2 * INCH}" cy="{INCH}"/><a:chOff x="0" y="0"/><a:chExt cx="{2 * INCH}" cy="{INCH}"/></a:xfrm></xdr:grpSpPr>'
        + "".join(
            f'<xdr:sp><xdr:nvSpPr><xdr:cNvPr id="{6 + i}" name="Part"/><xdr:cNvSpPr/></xdr:nvSpPr><xdr:spPr><a:xfrm><a:off x="{i * INCH}" y="0"/><a:ext cx="{INCH}" cy="{INCH}"/></a:xfrm>'
            f'<a:prstGeom prst="{shape}"/>{_scheme(color)}</xdr:spPr></xdr:sp>'
            for i, (shape, color) in enumerate((("hexagon", "accent2"), ("star5", "accent3"))))
        + "</xdr:grpSp>"
    )
    drawing = (f'{XML}<xdr:wsDr xmlns:xdr="{xdr}" xmlns:a="{A}" xmlns:r="{NS_OFFICE}">'
               + anchor(6, 0, 13, 15, chart_frame) + anchor(6, 16, 10, 19, callout) + picture + anchor(3, 11, 5, 16, group) + "</xdr:wsDr>")
    # The chart keeps no copy of its values, so they come from the cells.
    chart = _chart("North and south", '<c:barChart><c:barDir val="col"/><c:grouping val="clustered"/>'
                   + _chart_series(0, "North", north, months, "accent1", cached=False)
                   + _chart_series(1, "South", south, months, "accent3", cached=False, column="C") + "@ids</c:barChart>")
    styles_row = "".join([
        '<row r="1" ht="30" customHeight="1">' + text("A1", "Formats, borders and merged cells", 3) + "</row>",
        '<row r="3">' + text("A3", "Thick box", 4) + text("C3", "Double line", 5) + text("E3", "Diagonal", 6) + "</row>",
        '<row r="5" ht="60" customHeight="1">' + text("A5", "Turned", 7) + text("C5", "Stacked", 8) + text("E5", "Indented", 9) + "</row>",
        '<row r="7">' + text("A7", "Struck", 10) + text("C7", "Pattern", 11) + text("E7", "Gradient", 12) + "</row>",
        '<row r="9"><c r="A9" t="str"><f>HYPERLINK("https://example.com/ports","Port list")</f><v>Port list</v></c>'
        + text("C9", "Go to sales", 13) + number("E9", -42.5, 14) + "</row>",
    ])
    formats = sheet(
        styles_row,
        before='<sheetFormatPr baseColWidth="10" defaultRowHeight="16"/>',
        after='<mergeCells count="1"><mergeCell ref="A1:F1"/></mergeCells>'
              '<hyperlinks><hyperlink ref="C9" location="Sales!A1" display="Go to sales"/></hyperlinks>',
    )

    def border(**sides):
        return "<border{}>".format(sides.pop("flags", "")) + "".join(
            f'<{side} style="{sides[side][0]}"><color rgb="FF{sides[side][1]}"/></{side}>' if side in sides else f"<{side}/>"
            for side in ("left", "right", "top", "bottom", "diagonal")) + "</border>"

    box = {side: ("thick", "2F6FBF") for side in ("left", "right", "top", "bottom")}
    cell_formats = [
        'numFmtId="0"', 'numFmtId="0"', 'numFmtId="9"',
        ('fontId="1" fillId="2"', '<alignment horizontal="center" vertical="center"/>'),
        'borderId="1"', 'borderId="2"', 'borderId="3"',
        ('borderId="4"', '<alignment textRotation="45"/>'), ('', '<alignment textRotation="255" vertical="center"/>'),
        ('', '<alignment horizontal="left" indent="2" vertical="top"/>'),
        'fontId="2"', 'fillId="3"', 'fillId="4"', 'fontId="3"', 'numFmtId="164"',
    ]
    xfs = "".join(
        f"<xf {f}/>" if isinstance(f, str) else f"<xf {f[0]}>{f[1]}</xf>" for f in cell_formats)
    styles = (
        f'{XML}<styleSheet xmlns="{SHEET}"><numFmts count="1"><numFmt numFmtId="164" formatCode="0.00;[Red]-0.00"/></numFmts>'
        '<fonts count="4"><font><sz val="11"/><color theme="1"/><name val="Arial"/></font>'
        '<font><b/><sz val="18"/><color theme="0"/><name val="Arial"/></font>'
        '<font><strike/><i/><sz val="11"/><color rgb="FFE15A4A"/><name val="Arial"/></font>'
        '<font><u/><sz val="11"/><color theme="10"/><name val="Arial"/></font></fonts>'
        '<fills count="5"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill>'
        '<fill><patternFill patternType="solid"><fgColor theme="4" tint="-0.25"/></patternFill></fill>'
        '<fill><patternFill patternType="mediumGray"><fgColor rgb="FF5B4BDB"/><bgColor rgb="FFFFFFFF"/></patternFill></fill>'
        '<fill><gradientFill degree="90"><stop position="0"><color rgb="FFE0A100"/></stop><stop position="1"><color rgb="FFE15A4A"/></stop></gradientFill></fill></fills>'
        "<borders count=\"5\">" + border() + border(**box) + border(bottom=("double", "E15A4A"), top=("dashed", "0E8A84"))
        + border(diagonal=("thin", "5B4BDB"), flags=' diagonalUp="1" diagonalDown="1"')
        + border(left=("dotted", "2E8B57"), right=("mediumDashed", "2E8B57")) + "</borders>"
        f'<cellXfs count="{len(cell_formats)}">{xfs}</cellXfs>'
        '<dxfs count="1"><dxf><font><b/><color rgb="FFE15A4A"/></font></dxf></dxfs></styleSheet>'
    )
    workbook = (f'{XML}<workbook xmlns="{SHEET}" xmlns:r="{NS_OFFICE}"><sheets><sheet name="Sales" sheetId="1" r:id="rId1"/>'
                '<sheet name="Formats" sheetId="2" r:id="rId2"/><sheet name="Secret" sheetId="3" state="hidden" r:id="rId3"/></sheets></workbook>')
    return _zip([
        ("[Content_Types].xml", _types([("svg", "image/svg+xml")], [
            ("/xl/workbook.xml", "spreadsheetml.sheet.main"), ("/xl/styles.xml", "spreadsheetml.styles"), ("/xl/theme/theme1.xml", "theme"),
            *((f"/xl/worksheets/sheet{i}.xml", "spreadsheetml.worksheet") for i in (1, 2, 3)),
            ("/xl/tables/table1.xml", "spreadsheetml.table"), ("/xl/comments1.xml", "spreadsheetml.comments"),
            ("/xl/drawings/drawing1.xml", "drawing"), ("/xl/charts/chart1.xml", "drawingml.chart")])),
        ("_rels/.rels", _rels([("rId1", "officeDocument", "xl/workbook.xml", False)])),
        ("xl/workbook.xml", workbook),
        ("xl/_rels/workbook.xml.rels", _rels([
            *((f"rId{i}", "worksheet", f"worksheets/sheet{i}.xml", False) for i in (1, 2, 3)),
            ("rId4", "styles", "styles.xml", False), ("rId5", "theme", "theme/theme1.xml", False)])),
        ("xl/theme/theme1.xml", _THEME), ("xl/styles.xml", styles),
        ("xl/worksheets/sheet1.xml", sales.replace('<legacyDrawing r:id="rIdVml"/>', "")),
        ("xl/worksheets/_rels/sheet1.xml.rels", _rels([
            ("rIdDrawing", "drawing", "../drawings/drawing1.xml", False), ("rIdTable", "table", "../tables/table1.xml", False),
            ("rIdNotes", "comments", "../comments1.xml", False)])),
        ("xl/worksheets/sheet2.xml", formats),
        ("xl/worksheets/sheet3.xml", sheet('<row r="1">' + text("A1", "Not shown") + "</row>")),
        ("xl/tables/table1.xml", table_part), ("xl/comments1.xml", comments),
        ("xl/drawings/drawing1.xml", drawing),
        ("xl/drawings/_rels/drawing1.xml.rels", _rels([("rIdChart", "chart", "../charts/chart1.xml", False), ("rIdBadge", "image", "../media/badge.svg", False)])),
        ("xl/charts/chart1.xml", chart), ("xl/media/badge.svg", _BADGE_SVG),
    ])


def build_features_docx():
    """A document with headings, fields, symbol bullets and three sections."""
    def heading(level, text):
        return para(docx_run(text), style=f"Heading{level}")

    def field(code, result):
        # Everything in one run, as some programs write it.
        return (f'<w:r><w:fldChar w:fldCharType="begin"/><w:instrText xml:space="preserve"> {code} </w:instrText>'
                f'<w:fldChar w:fldCharType="separate"/><w:t>{result}</w:t><w:fldChar w:fldCharType="end"/></w:r>')

    def item(text):
        return ('<w:p><w:pPr><w:numPr><w:ilvl w:val="0"/><w:numId w:val="1"/></w:numPr></w:pPr>'
                f"{docx_run(text)}</w:p>")

    def section(landscape=False, references=""):
        width, height = (15840, 12240) if landscape else (12240, 15840)
        orient = ' w:orient="landscape"' if landscape else ""
        return (f'<w:sectPr>{references}<w:pgSz w:w="{width}" w:h="{height}"{orient}/>'
                '<w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" w:header="720" w:footer="720"/></w:sectPr>')

    references = '<w:headerReference w:type="default" r:id="rIdHeader"/><w:footerReference w:type="default" r:id="rIdFooter"/>'
    body = "".join([
        heading(1, "Harbor guide"),
        para(docx_run("A short guide that uses headings, fields and sections.")),
        heading(2, "Before you sail"),
        item("Check the weather"), item("Count the life jackets"),
        para(docx_run("Total: "), field("=SUM(ABOVE)", "430")),
        f"<w:p><w:pPr>{section(references=references)}</w:pPr></w:p>",
        heading(1, "Wide chart of tides"),
        table([["Hour", "00", "04", "08", "12", "16", "20"], ["Height", "1.2", "2.8", "3.1", "1.4", "0.9", "2.2"]]),
        f"<w:p><w:pPr>{section(landscape=True)}</w:pPr></w:p>",
        heading(1, "After the trip"),
        para(docx_run("Tie up the boat and sign the log.")),
        section(),
    ])
    names = f'xmlns:w="{W}" xmlns:r="{R}"'
    document = f"{XML}<w:document {names}><w:body>{body}</w:body></w:document>"
    header = f'{XML}<w:hdr {names}>{para(docx_run("HARBOR GUIDE", bold=True, color="0E8A84"))}</w:hdr>'
    footer = f'{XML}<w:ftr {names}><w:p>{docx_run("Page ")}{field("PAGE", "1")}{docx_run(" of ")}{field("NUMPAGES", "1")}</w:p></w:ftr>'
    numbering = (
        f'{XML}<w:numbering xmlns:w="{W}"><w:abstractNum w:abstractNumId="0"><w:lvl w:ilvl="0"><w:start w:val="1"/><w:numFmt w:val="bullet"/>'
        '<w:lvlText w:val=""/><w:lvlJc w:val="left"/><w:pPr><w:ind w:left="720" w:hanging="360"/></w:pPr>'
        '<w:rPr><w:rFonts w:ascii="Symbol" w:hAnsi="Symbol"/></w:rPr></w:lvl></w:abstractNum><w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num></w:numbering>'
    )
    styles = (
        f'{XML}<w:styles xmlns:w="{W}"><w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/>'
        '<w:rPr><w:rFonts w:ascii="Calibri" w:hAnsi="Calibri"/><w:color w:val="1B2A41"/><w:sz w:val="24"/></w:rPr></w:style>'
        + "".join(
            f'<w:style w:type="paragraph" w:styleId="Heading{n}"><w:name w:val="heading {n}"/><w:basedOn w:val="Normal"/>'
            f'<w:pPr><w:spacing w:before="240" w:after="120"/><w:outlineLvl w:val="{n - 1}"/></w:pPr><w:rPr><w:b/><w:color w:val="{color}"/><w:sz w:val="{size}"/></w:rPr></w:style>'
            for n, size, color in ((1, 40, "0E8A84"), (2, 30, "E15A4A")))
        + "</w:styles>"
    )
    return _zip([
        ("[Content_Types].xml", _types([], [(f"/word/{n}.xml", f"wordprocessingml.{t}") for n, t in (
            ("document", "document.main"), ("styles", "styles"), ("numbering", "numbering"), ("header1", "header"), ("footer1", "footer"))])),
        ("_rels/.rels", _rels([("rId1", "officeDocument", "word/document.xml", False)])),
        ("word/document.xml", document), ("word/styles.xml", styles), ("word/numbering.xml", numbering),
        ("word/header1.xml", header), ("word/footer1.xml", footer),
        ("word/_rels/document.xml.rels", _rels([
            ("rIdStyles", "styles", "styles.xml", False), ("rIdNumbering", "numbering", "numbering.xml", False),
            ("rIdHeader", "header", "header1.xml", False), ("rIdFooter", "footer", "footer1.xml", False)])),
    ])


def build_report_docx():
    """A report with most of what Word documents hold, on four pages."""
    wp = "http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing"
    wps = "http://schemas.microsoft.com/office/word/2010/wordprocessingShape"
    pic = "http://schemas.openxmlformats.org/drawingml/2006/picture"
    mc = "http://schemas.openxmlformats.org/markup-compatibility/2006"
    names = (f'xmlns:w="{W}" xmlns:r="{R}" xmlns:wp="{wp}" xmlns:a="{A}" xmlns:pic="{pic}" xmlns:c="{C}" '
             f'xmlns:wps="{wps}" xmlns:mc="{mc}" xmlns:v="urn:schemas-microsoft-com:vml"')
    long_text = ("The orchard had a dry spring and a wet summer, so the early trees carried little fruit "
                 "while the late ones did better than in any year since the new rows were planted. ")

    def run(text, props=""):
        properties = f"<w:rPr>{props}</w:rPr>" if props else ""
        return f'<w:r>{properties}<w:t xml:space="preserve">{_xml(text)}</w:t></w:r>'

    def p(content, style=None, props=""):
        name = f'<w:pStyle w:val="{style}"/>' if style else ""
        properties = f"<w:pPr>{name}{props}</w:pPr>" if name or props else ""
        return f"<w:p>{properties}{content}</w:p>"

    def mark(kind):
        return f'<w:r><w:fldChar w:fldCharType="{kind}"/></w:r>'

    def field(code, result, props=""):
        return (mark("begin") + f'<w:r><w:instrText xml:space="preserve"> {code} </w:instrText></w:r>'
                + mark("separate") + run(result, props) + mark("end"))

    def heading(level, text, bookmark, start=False):
        page = "<w:r><w:lastRenderedPageBreak/></w:r>" if start else ""
        return p(f'<w:bookmarkStart w:id="{bookmark}" w:name="_Toc{bookmark}"/>{page}{run(text)}'
                 f'<w:bookmarkEnd w:id="{bookmark}"/>', f"Heading{level}")

    def entry(level, text, bookmark, page, first=False, last=False):
        begin = (mark("begin") + '<w:r><w:instrText xml:space="preserve"> TOC \\o "1-2" \\h </w:instrText></w:r>'
                 + mark("separate")) if first else ""
        end = mark("end") if last else ""
        return p(f'{begin}<w:hyperlink w:anchor="_Toc{bookmark}">{run(text)}<w:r><w:tab/></w:r>'
                 f'{field(f"PAGEREF _Toc{bookmark} " + chr(92) + "h", page)}</w:hyperlink>{end}', f"TOC{level}")

    def item(text, number, level=0):
        return p(run(text), "ListParagraph",
                 f'<w:numPr><w:ilvl w:val="{level}"/><w:numId w:val="{number}"/></w:numPr>')

    def cell(text, props="", align=""):
        return f"<w:tc><w:tcPr>{props}</w:tcPr>{p(run(text), None, align)}</w:tc>"

    def anchor(cx, cy, horizontal, vertical, wrap, content, behind=0):
        return (f'<w:r><w:drawing><wp:anchor behindDoc="{behind}" distT="0" distB="114300">{horizontal}{vertical}'
                f'<wp:extent cx="{cx}" cy="{cy}"/>{wrap}<wp:docPr id="9" name="Drawing"/>'
                f"<a:graphic>{content}</a:graphic></wp:anchor></w:drawing></w:r>")

    chart = ('<w:r><w:drawing><wp:inline><wp:extent cx="4572000" cy="2286000"/><wp:docPr id="3" name="Chart"/><a:graphic>'
             f'<a:graphicData uri="{C}"><c:chart r:id="rIdChart"/></a:graphicData></a:graphic></wp:inline></w:drawing></w:r>')
    note_box = (
        '<mc:AlternateContent><mc:Choice Requires="wps">'
        + anchor(2286000, 685800,
                 '<wp:positionH relativeFrom="margin"><wp:align>right</wp:align></wp:positionH>',
                 '<wp:positionV relativeFrom="paragraph"><wp:posOffset>0</wp:posOffset></wp:positionV>', "<wp:wrapTopAndBottom/>",
                 f'<a:graphicData uri="{wps}"><wps:wsp><wps:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="2286000" cy="685800"/></a:xfrm>'
                 '<a:prstGeom prst="roundRect"><a:avLst/></a:prstGeom><a:solidFill><a:schemeClr val="accent3"/></a:solidFill></wps:spPr>'
                 f'<wps:txbx><w:txbxContent>{p(run("Pick on dry mornings", "<w:b/>"), None, chr(60) + "w:jc w:val=" + chr(34) + "center" + chr(34) + "/>")}'
                 '</w:txbxContent></wps:txbx><wps:bodyPr anchor="ctr"/></wps:wsp></a:graphicData>')
        + "</mc:Choice><mc:Fallback/></mc:AlternateContent>")
    equal = '<w:tcW w:w="2340" w:type="dxa"/>'
    merged = (
        '<w:tbl><w:tblPr><w:tblStyle w:val="Banded"/><w:tblW w:w="9360" w:type="dxa"/><w:tblLook w:val="04A0"/></w:tblPr>'
        "<w:tblGrid>" + '<w:gridCol w:w="2340"/>' * 4 + "</w:tblGrid>"
        f'<w:tr>{cell("Field", equal)}{cell("Harvest", chr(60) + "w:gridSpan w:val=" + chr(34) + "2" + chr(34) + "/>")}{cell("Notes", equal)}</w:tr>'
        + "".join(
            "<w:tr>" + cell(a, f'{equal}<w:vMerge{merge}/>') + cell(b, equal) + cell(c, equal, '<w:jc w:val="right"/>') + cell(d, equal) + "</w:tr>"
            for a, merge, b, c, d in (
                ("North", ' w:val="restart"', "Apples", "1,240 kg", "Early frost"), ("", "", "Pears", "860 kg", "Good color"),
                ("South", ' w:val="restart"', "Plums", "430 kg", "Small fruit"), ("", "", "Cherries", "210 kg", "Birds")))
        + "</w:tbl>")
    rows = "".join(
        ('<w:tr><w:trPr><w:tblHeader/></w:trPr>' if i == 0 else "<w:tr>")
        + "".join(cell(text, f'<w:tcW w:w="{width}" w:type="dxa"/>') for text, width in zip(row, (1600, 5360, 2400))) + "</w:tr>"
        for i, row in enumerate([("Day", "Work", "Hours")] + [
            (f"Day {n}", f"Picked row {n} and cleared the grass below the trees", str(4 + n % 5)) for n in range(1, 37)]))
    log = ('<w:tbl><w:tblPr><w:tblStyle w:val="TableGrid"/><w:tblW w:w="5000" w:type="pct"/><w:jc w:val="center"/></w:tblPr>'
           f"{rows}</w:tbl>")
    margins = '<w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" w:header="720" w:footer="720"/>'
    body = "".join([
        p(run("Orchard report"), "Title"),
        entry(1, "The season", 1, "1", first=True), entry(2, "What to do next", 2, "1"), entry(1, "Harvest", 3, "2"), entry(1, "Work log", 4, "3", last=True),
        heading(1, "The season", 1),
        p(run(long_text) + run("All weights are after sorting") + '<w:r><w:rPr><w:vertAlign w:val="superscript"/></w:rPr><w:footnoteReference w:id="2"/></w:r>'
          + run(". ") + run(long_text), None, '<w:jc w:val="both"/>'),
        p(run("Rain fell on ") + f'<w:del w:id="90" w:author="A">{run("12 days").replace("w:t ", "w:delText ").replace("w:t>", "w:delText>")}</w:del>'
          f'<w:ins w:id="91" w:author="A">{run("19 days", "<w:highlight w:val=" + chr(34) + "yellow" + chr(34) + "/>")}</w:ins>'
          + run(", see ") + f'<w:hyperlink r:id="rIdWeb">{run("the weather page", "<w:rStyle w:val=" + chr(34) + "Hyperlink" + chr(34) + "/>")}</w:hyperlink>' + run(".")),
        p(run("Order new ladders before the end of March."), None,
          '<w:pBdr>' + "".join(f'<w:{side} w:val="single" w:sz="8" w:space="4" w:color="0E8A84"/>' for side in ("top", "left", "bottom", "right"))
          + '</w:pBdr><w:shd w:val="clear" w:color="auto" w:fill="E7F3F2"/><w:ind w:left="360" w:right="360"/>'),
        heading(2, "What to do next", 2),
        item("Prune the old trees", 1), item("Start with the north field", 1, 1), item("Leave the young shoots", 1, 1), item("Mend the fence", 1),
        item("Gloves and saws", 2), item("A cart for the branches", 2),
        heading(1, "Harvest", 3, start=True),
        p(note_box + run("The table shows the weight of each kind of fruit.")),
        merged,
        p(chart, None, '<w:spacing w:before="240"/><w:jc w:val="center"/>'),
        p(run("Name:") + '<w:r><w:tab/></w:r>' + run("Rowan Field") + '<w:r><w:tab/></w:r>' + run("12 October"), None,
          '<w:tabs><w:tab w:val="left" w:pos="1440"/><w:tab w:val="right" w:pos="9360"/></w:tabs>'),
        heading(1, "Work log", 4, start=True),
        log,
        p(run("The end.")),
        '<w:sectPr><w:headerReference w:type="default" r:id="rIdHeader"/><w:headerReference w:type="first" r:id="rIdFirst"/>'
        f'<w:footerReference w:type="default" r:id="rIdFooter"/><w:pgSz w:w="12240" w:h="15840"/>{margins}<w:titlePg/></w:sectPr>',
    ])
    watermark = ('<w:r><w:pict><v:shape id="mark" type="#_x0000_t136" style="position:absolute;margin-left:0;margin-top:0;width:420pt;height:105pt;'
                 'rotation:315;z-index:-251658752;mso-position-horizontal:center;mso-position-horizontal-relative:margin;'
                 'mso-position-vertical:center;mso-position-vertical-relative:margin" fillcolor="silver" stroked="f">'
                 '<v:fill opacity=".5"/><v:textpath style="font-family:&quot;Calibri&quot;" string="DRAFT"/></v:shape></w:pict></w:r>')
    header = f'{XML}<w:hdr {names}>{p(watermark + run("Orchard report") + "<w:r><w:tab/></w:r><w:r><w:tab/></w:r>" + run("2026"), "Header")}</w:hdr>'
    first = f'{XML}<w:hdr {names}>{p(run("Field office", "<w:smallCaps/>"), "Header")}</w:hdr>'
    footer = f'{XML}<w:ftr {names}>{p(run("Page ") + field("PAGE", "1") + run(" of ") + field("NUMPAGES", "4"), None, "<w:jc w:val=" + chr(34) + "center" + chr(34) + "/>")}</w:ftr>'
    footnotes = (f'{XML}<w:footnotes {names}><w:footnote w:type="separator" w:id="0"><w:p/></w:footnote><w:footnote w:id="2">'
                 + p('<w:r><w:rPr><w:vertAlign w:val="superscript"/></w:rPr><w:footnoteRef/></w:r>' + run(" Fruit that was too small is not counted."), "FootnoteText")
                 + "</w:footnote></w:footnotes>")

    def level(n, kind, text, left, font=""):
        return (f'<w:lvl w:ilvl="{n}"><w:start w:val="1"/><w:numFmt w:val="{kind}"/><w:lvlText w:val="{text}"/><w:lvlJc w:val="left"/>'
                f'<w:pPr><w:ind w:left="{left}" w:hanging="360"/></w:pPr>{font}</w:lvl>')

    numbering = (
        f'{XML}<w:numbering {names}><w:abstractNum w:abstractNumId="0">{level(0, "decimal", "%1.", 720)}{level(1, "lowerLetter", "%2)", 1440)}</w:abstractNum>'
        '<w:abstractNum w:abstractNumId="1">' + level(0, "bullet", "\uf0fc", 720, '<w:rPr><w:rFonts w:ascii="Wingdings" w:hAnsi="Wingdings"/></w:rPr>')
        + '</w:abstractNum><w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num><w:num w:numId="2"><w:abstractNumId w:val="1"/></w:num></w:numbering>')

    def style(kind, name, label, based="", ppr="", rpr="", extra="", default=""):
        parent = f'<w:basedOn w:val="{based}"/>' if based else ""
        return (f'<w:style w:type="{kind}"{default} w:styleId="{name}"><w:name w:val="{label}"/>{parent}'
                f"<w:pPr>{ppr}</w:pPr><w:rPr>{rpr}</w:rPr>{extra}</w:style>")

    grid = "".join(f'<w:{side} w:val="single" w:sz="4" w:space="0" w:color="auto"/>' for side in ("top", "left", "bottom", "right", "insideH", "insideV"))
    teal = "".join(f'<w:{side} w:val="single" w:sz="4" w:space="0" w:color="0E8A84"/>' for side in ("top", "bottom", "insideH"))
    cells = '<w:tblCellMar><w:left w:w="108" w:type="dxa"/><w:right w:w="108" w:type="dxa"/></w:tblCellMar>'
    tight = '<w:spacing w:after="0" w:line="240" w:lineRule="auto"/>'
    leader = '<w:tabs><w:tab w:val="right" w:leader="dot" w:pos="9350"/></w:tabs><w:spacing w:after="60"/>'
    styles = (
        f'{XML}<w:styles {names}><w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:asciiTheme="minorHAnsi" w:hAnsiTheme="minorHAnsi"/><w:sz w:val="22"/></w:rPr></w:rPrDefault>'
        '<w:pPrDefault><w:pPr><w:spacing w:after="160" w:line="259" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>'
        + style("paragraph", "Normal", "Normal", default=' w:default="1"')
        + style("paragraph", "Title", "Title", "Normal", '<w:spacing w:after="240" w:line="240" w:lineRule="auto"/>', '<w:color w:val="14324F"/><w:sz w:val="56"/>')
        + style("paragraph", "Heading1", "heading 1", "Normal", '<w:keepNext/><w:spacing w:before="240" w:after="80"/><w:outlineLvl w:val="0"/>', '<w:b/><w:color w:val="0E8A84"/><w:sz w:val="32"/>')
        + style("paragraph", "Heading2", "heading 2", "Heading1", '<w:outlineLvl w:val="1"/>', '<w:color w:val="E15A4A"/><w:sz w:val="26"/>')
        + style("paragraph", "TOC1", "toc 1", "Normal", leader)
        + style("paragraph", "TOC2", "toc 2", "Normal", leader + '<w:ind w:left="220"/>')
        + style("paragraph", "ListParagraph", "List Paragraph", "Normal", '<w:ind w:left="720"/><w:contextualSpacing/>')
        + style("paragraph", "Header", "header", "Normal", '<w:tabs><w:tab w:val="center" w:pos="4680"/><w:tab w:val="right" w:pos="9360"/></w:tabs>' + tight, '<w:color w:val="808080"/>')
        + style("paragraph", "FootnoteText", "footnote text", "Normal", tight, '<w:sz w:val="18"/>')
        + style("character", "Hyperlink", "Hyperlink", rpr='<w:color w:val="2F6FBF"/><w:u w:val="single"/>')
        + style("table", "TableNormal", "Normal Table", extra=f"<w:tblPr>{cells}</w:tblPr>", default=' w:default="1"')
        + style("table", "TableGrid", "Table Grid", "TableNormal", tight, extra=f"<w:tblPr><w:tblBorders>{grid}</w:tblBorders></w:tblPr>")
        + style("table", "Banded", "Banded", "TableNormal", tight, extra=(
            f'<w:tblPr><w:tblStyleRowBandSize w:val="1"/><w:tblBorders>{teal}</w:tblBorders></w:tblPr>'
            '<w:tblStylePr w:type="firstRow"><w:rPr><w:b/><w:color w:val="FFFFFF"/></w:rPr><w:tcPr><w:shd w:val="clear" w:color="auto" w:fill="0E8A84"/></w:tcPr></w:tblStylePr>'
            '<w:tblStylePr w:type="firstCol"><w:rPr><w:b/></w:rPr></w:tblStylePr>'
            '<w:tblStylePr w:type="band1Horz"><w:tcPr><w:shd w:val="clear" w:color="auto" w:fill="E7F3F2"/></w:tcPr></w:tblStylePr>'))
        + "</w:styles>")
    settings = (f'{XML}<w:settings {names}><w:defaultTabStop w:val="720"/><w:compat><w:compatSetting w:name="compatibilityMode" '
                'w:uri="http://schemas.microsoft.com/office/word" w:val="15"/></w:compat></w:settings>')
    bars = _chart("Harvest by field", '<c:barChart><c:barDir val="col"/><c:grouping val="clustered"/>'
                  + _chart_series(0, "North", [1240, 860], ["Apples", "Pears"], "accent1")
                  + _chart_series(1, "South", [430, 210], ["Apples", "Pears"], "accent2") + "@ids</c:barChart>")
    return _zip([
        ("[Content_Types].xml", _types([], [(f"/word/{n}.xml", f"wordprocessingml.{t}") for n, t in (
            ("document", "document.main"), ("styles", "styles"), ("numbering", "numbering"), ("settings", "settings"),
            ("footnotes", "footnotes"), ("header1", "header"), ("header2", "header"), ("footer1", "footer"))]
            + [("/word/charts/chart1.xml", "drawingml.chart"), ("/word/theme/theme1.xml", "theme")])),
        ("_rels/.rels", _rels([("rId1", "officeDocument", "word/document.xml", False)])),
        ("word/document.xml", f"{XML}<w:document {names}><w:body>{body}</w:body></w:document>"),
        ("word/styles.xml", styles), ("word/numbering.xml", numbering), ("word/settings.xml", settings),
        ("word/footnotes.xml", footnotes), ("word/header1.xml", header), ("word/header2.xml", first), ("word/footer1.xml", footer),
        ("word/theme/theme1.xml", _THEME), ("word/charts/chart1.xml", bars),
        ("word/_rels/document.xml.rels", _rels([
            ("rIdStyles", "styles", "styles.xml", False), ("rIdNumbering", "numbering", "numbering.xml", False),
            ("rIdSettings", "settings", "settings.xml", False), ("rIdNotes", "footnotes", "footnotes.xml", False),
            ("rIdTheme", "theme", "theme/theme1.xml", False), ("rIdChart", "chart", "charts/chart1.xml", False),
            ("rIdHeader", "header", "header1.xml", False), ("rIdFirst", "header", "header2.xml", False),
            ("rIdFooter", "footer", "footer1.xml", False), ("rIdWeb", "hyperlink", "https://example.com/weather", True)])),
    ])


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
    pptx = build_pptx()
    xlsx = build_xlsx()
    doc = build_doc()
    formatted_doc = build_formatted_doc()
    drawings_doc = build_drawings_doc()
    damaged_doc = build_formatted_doc(damaged=True)
    workbook = xls_fixture.workbook_stream(docx_png(8, 6, (14, 122, 254)))
    xls = compound_file([("Workbook", workbook.ljust(4096, b"\0"))], linked=True)
    encrypted_xls = compound_file([("Workbook", (
        xls_fixture.begin(xls_fixture.WORKBOOK)
        + xls_fixture.record(0x2F, bytes(6))).ljust(4096, b"\0"))], linked=True)
    ppt = compound_file([(name, data if name == "Current User" else data.ljust(4096, b"\0"))
                         for name, data in ppt_fixture.write()], linked=True, root_class=SLIDES_CLASS)
    formats_xlsx = build_formats_xlsx()
    encrypted_xlsx = compound_file([("EncryptedPackage", b"\x00")])
    outline_pdf = build_pdf(
        [
            ("Start", LETTER, COLORS[0], 0),
            ("Middle", LETTER, COLORS[1], 0),
            ("Detail", LETTER, COLORS[2], 0),
        ],
        outline=[
            ("Start", 0, []),
            ("Middle", 1, [("Detail", 2, [])]),
            ("Loose", None, []),
        ],
    )

    for directory in OUTPUTS:
        directory.mkdir(parents=True, exist_ok=True)
        (directory / "sample.pdf").write_bytes(sample)
        (directory / "rotated.pdf").write_bytes(rotated)
        (directory / "corrupt.pdf").write_bytes(corrupt)
        (directory / "article.pdf").write_bytes(article)
        (directory / "sample.docx").write_bytes(docx)
        (directory / "sample.pptx").write_bytes(pptx)
        (directory / "sample.xlsx").write_bytes(xlsx)
        (directory / "sample.xls").write_bytes(xls)
        (directory / "encrypted.xls").write_bytes(encrypted_xls)
        (directory / "sample.ppt").write_bytes(ppt)
        (directory / "sample.doc").write_bytes(doc)
        (directory / "formatted.doc").write_bytes(formatted_doc)
        (directory / "drawings.doc").write_bytes(drawings_doc)
        (directory / "sample.csv").write_bytes(build_sample_csv().encode())
        (directory / "sample.txt").write_bytes(build_sample_text().encode())
        (directory / "sample.md").write_bytes(SAMPLE_MARKDOWN.encode())
        (directory / "encrypted.xlsx").write_bytes(encrypted_xlsx)
        (directory / "formats.xlsx").write_bytes(formats_xlsx)
        (directory / "outline.pdf").write_bytes(outline_pdf)
        (directory / "scanned.pdf").write_bytes(build_scanned_pdf())
        (directory / "colorful.pdf").write_bytes(build_colorful_pdf())
        (directory / "colorful.docx").write_bytes(build_colorful_docx())
        (directory / "colorful.pptx").write_bytes(build_colorful_pptx())
        (directory / "colorful.xlsx").write_bytes(build_colorful_xlsx())
        (directory / "features.docx").write_bytes(build_features_docx())
        (directory / "report.docx").write_bytes(build_report_docx())
        (directory / "features.pptx").write_bytes(build_features_pptx())
        (directory / "features.xlsx").write_bytes(build_features_xlsx())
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
    # Only tests need a damaged file.
    (OUTPUTS[0] / "damaged.doc").write_bytes(damaged_doc)
    (OUTPUTS[0] / "table.wmf").write_bytes(metafile_fixture.table_wmf())
    (OUTPUTS[0] / "chart.emf").write_bytes(metafile_fixture.chart_emf())


if __name__ == "__main__":
    main()
