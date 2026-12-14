#!/usr/bin/env python3
"""Generate the README architecture diagram, one SVG per colour scheme.

Two files rather than one self-switching file: GitHub strips <style> blocks
from inline SVG, so a `prefers-color-scheme` media query inside the document
is silently dropped. The README pairs them with <picture>, which GitHub does
honour.

  architecture-{light,dark}.svg — the browser's path (Route 53, then the
                                  ALB, then HTTPS to the private NGINX
                                  backend on its own self-signed
                                  certificate) and
                                  the manual steps in order: you add the
                                  two records, ACM looks up the validation
                                  CNAME and issues the certificate, and
                                  you swap it onto the listener in place
                                  of the self-signed one.

Run:  python make_diagram.py
"""

import os

HERE = os.path.dirname(os.path.abspath(__file__))

FONT = "-apple-system, BlinkMacSystemFont, Segoe UI, Helvetica, Arial, sans-serif"

THEMES = {
    "dark": {
        "bg": "#0d1117", "panel": "#161b22", "text": "#e6edf3",
        "muted": "#8b949e", "rule": "#30363d",
        "purple": "#c39be8", "green": "#3fb950", "blue": "#58a6ff",
        "amber": "#f2c163", "navy": "#c8d6e8", "pink": "#f778ba",
    },
    "light": {
        "bg": "#ffffff", "panel": "#f6f8fa", "text": "#1f2328",
        "muted": "#59636e", "rule": "#d1d9e0",
        "purple": "#8250df", "green": "#1a7f37", "blue": "#0969da",
        "amber": "#9a6700", "navy": "#475467", "pink": "#bf3989",
    },
}

# Lucide icon paths, on a 24-unit grid.
ICONS = {
    "globe": ['<circle cx="12" cy="12" r="10"/>',
              '<path d="M12 2a14.5 14.5 0 0 0 0 20 14.5 14.5 0 0 0 0-20"/>',
              '<path d="M2 12h20"/>'],
    "user": ['<circle cx="12" cy="8" r="5"/>',
             '<path d="M20 21a8 8 0 0 0-16 0"/>'],
    "signpost": ['<path d="M12 13v8"/>', '<path d="M12 3v3"/>',
                 '<path d="M18 6a2 2 0 0 1 1.387.56l2.307 2.22a1 1 0 0 1 0 '
                 '1.44l-2.307 2.22A2 2 0 0 1 18 13H6a2 2 0 0 1-1.387-.56l-2.306'
                 '-2.22a1 1 0 0 1 0-1.44l2.306-2.22A2 2 0 0 1 6 6z"/>'],
    "server": ['<rect width="20" height="8" x="2" y="2" rx="2" ry="2"/>',
               '<rect width="20" height="8" x="2" y="14" rx="2" ry="2"/>',
               '<line x1="6" x2="6.01" y1="6" y2="6"/>',
               '<line x1="6" x2="6.01" y1="18" y2="18"/>'],
    "badge": ['<path d="M3.85 8.62a4 4 0 0 1 4.78-4.77 4 4 0 0 1 6.74 0 4 4 0 '
              '0 1 4.78 4.78 4 4 0 0 1 0 6.74 4 4 0 0 1-4.77 4.78 4 4 0 0 '
              '1-6.75 0 4 4 0 0 1-4.78-4.77 4 4 0 0 1 0-6.76Z"/>',
              '<path d="m9 12 2 2 4-4"/>'],
    "split": ['<path d="M16 3h5v5"/>', '<path d="M8 3H3v5"/>',
              '<path d="M12 22v-8.3a4 4 0 0 0-1.172-2.872L3 3"/>',
              '<path d="m15 9 6-6"/>'],
    "network": ['<rect x="16" y="16" width="6" height="6" rx="1"/>',
                '<rect x="2" y="16" width="6" height="6" rx="1"/>',
                '<rect x="9" y="2" width="6" height="6" rx="1"/>',
                '<path d="M5 16v-3a1 1 0 0 1 1-1h12a1 1 0 0 1 1 1v3"/>',
                '<path d="M12 12V8"/>'],
}


def _esc(s):
    """Escape the three characters that matter in SVG text."""
    return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


# ==============================================================================
# Layout
# ==============================================================================
#
# Two columns inside the AWS box: the DNS and certificate side on top, the
# traffic path below it. Solid edges carry traffic (green HTTPS from the
# browser, amber the redirect, navy HTTPS from the ALB to the backend,
# whose self-signed certificate the ALB does not validate); dashed edges
# are DNS and the certificate. The circled numbers are the order of the manual steps:
# ① the alb-acm record and ② the validation CNAME, both added by you;
# ③ ACM finding the CNAME; ④ you putting the issued certificate on the
# listener in place of the self-signed one it started with.
# ==============================================================================

AW, AH = 1640, 760
NH = 96                                    # node height
TITLE_PX, SUB_PX, EDGE_PX = 24, 16, 16

AWS_BOX = (490, 30, 1110, 690)             # x, y, w, h

# id: (x, y, width, colour key, icon, title, subtitle)
NODES = {
    "admin":   (40, 70, 300, "purple", "user", "You",
                "add two records, swap the cert"),
    "browser": (40, 330, 300, "purple", "globe", "Browser",
                "https://alb-acm.<zone>"),
    "route53": (560, 70, 420, "navy", "signpost", "Route 53 zone",
                "alb-acm CNAME · validation CNAME"),
    "acm":     (1140, 70, 440, "blue", "badge", "ACM certificate",
                "PENDING_VALIDATION → ISSUED"),
    "alb":     (560, 330, 420, "green", "split", "ALB :443 · :80",
                "self-signed → ACM cert · :80 → 301"),
    "backend": (1140, 330, 440, "navy", "server", "NGINX :443",
                "self-signed, 10 years · private subnet"),
    "nat":     (1140, 560, 440, "navy", "network", "NAT gateway",
                "public subnet · outbound only"),
}


def _r(nid):
    """Return the bounding box and centre of a node.

    Args:
        nid: Key into NODES.

    Returns:
        (left, top, right, bottom, centre-x, centre-y).
    """
    x, y, w = NODES[nid][0], NODES[nid][1], NODES[nid][2]
    return x, y, x + w, y + NH, x + w / 2, y + NH / 2


# id: (path, colour key, label, label_x, label_y, anchor, dashed)
EDGES = {
    # DNS validation, in order.
    "e_cname": (f"M{_r('admin')[2]},118 H{_r('route53')[0] - 5}", "purple",
                "①② add records", 350, 108, "start", False),
    "e_check": (f"M{_r('acm')[0]},118 H{_r('route53')[2] + 5}", "blue",
                "③ validates", 1060, 108, "middle", True),
    "e_cert":  (f"M1240,{_r('acm')[3]} V250 H900 V{_r('alb')[1] - 5}",
                "blue", "④ you swap it onto :443", 1252, 240, "start", True),
    # The visitor's path.
    "e_dns":   (f"M190,{_r('browser')[1]} V250 H660 V{_r('route53')[3] + 5}",
                "navy", "DNS lookup", 202, 240, "start", True),
    "e_https": (f"M{_r('browser')[2]},360 H{_r('alb')[0] - 5}", "green",
                "HTTPS :443", 352, 350, "start", False),
    "e_http":  (f"M{_r('browser')[2]},400 H{_r('alb')[0] - 5}", "amber",
                ":80 → 301", 352, 390, "start", False),
    "e_back":  (f"M{_r('alb')[2]},378 H{_r('backend')[0] - 5}", "navy",
                "HTTPS :443", 1060, 368, "middle", False),
    "e_nat":   (f"M1360,{_r('backend')[3]} V{_r('nat')[1] - 5}", "navy",
                "apt + SSM", 1372, 500, "start", True),
}


def node_svg(nid, t):
    """Render one service box: rounded panel, icon, title, subtitle.

    Args:
        nid: Key into NODES.
        t: Theme colour map.

    Returns:
        The SVG fragment as a string.
    """
    x, y, w, key, icon, title, sub = NODES[nid]
    colour = t[key]
    scale = 1.25
    isz = 24 * scale
    ix, iy = x + 20, y + (NH - isz) / 2
    tx = x + 20 + isz + 14
    return "".join([
        f'<rect x="{x}" y="{y}" width="{w}" height="{NH}" rx="10" ry="10" '
        f'fill="{t["panel"]}" stroke="{colour}" stroke-width="2"/>',
        f'<g transform="translate({ix},{iy}) scale({scale})" fill="none" '
        f'stroke="{colour}" stroke-width="2" stroke-linecap="round" '
        f'stroke-linejoin="round">' + "".join(ICONS[icon]) + "</g>",
        f'<text x="{tx}" y="{y + NH/2 - 4}" font-family="{FONT}" '
        f'font-size="{TITLE_PX}" font-weight="600" fill="{t["text"]}">'
        f'{_esc(title)}</text>',
        f'<text x="{tx}" y="{y + NH/2 + 22}" font-family="{FONT}" '
        f'font-size="{SUB_PX}" fill="{t["muted"]}">{_esc(sub)}</text>',
    ])


def edge_svg(eid, t):
    """Render one arrow plus its label.

    Args:
        eid: Key into EDGES.
        t: Theme colour map.

    Returns:
        The SVG fragment as a string.
    """
    d, key, label, lx, ly, anchor, dashed = EDGES[eid]
    colour = t[key]
    dash = ' stroke-dasharray="7 6"' if dashed else ""
    out = (f'<path d="{d}" fill="none" stroke="{colour}" stroke-width="2"'
           f'{dash} marker-end="url(#a_{eid})"/>')
    if label:
        out += (f'<text x="{lx}" y="{ly}" text-anchor="{anchor}" '
                f'font-family="{FONT}" font-size="{EDGE_PX}" font-weight="600" '
                f'fill="{colour}">{_esc(label)}</text>')
    return out


def _box(box, label, t):
    """Render the dashed AWS boundary with its caption."""
    x, y, w, h = box
    return (f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="14" '
            f'fill="none" stroke="{t["rule"]}" stroke-width="2" '
            f'stroke-dasharray="10 8"/>'
            f'<text x="{x + 20}" y="{y + 30}" font-family="{FONT}" '
            f'font-size="18" font-weight="600" fill="{t["muted"]}">'
            f'{_esc(label)}</text>')


def _legend(t):
    """Render the key for edge colours and dashes, bottom left."""
    x, y = 40, 560
    rows = [("green", False, "HTTPS (self-signed, then ACM)"),
            ("amber", False, "redirect to HTTPS"),
            ("navy", False, "HTTPS to the backend (not validated)"),
            ("muted", True, "DNS and the certificate")]
    out = []
    for i, (key, dashed, text) in enumerate(rows):
        yy = y + i * 32
        dash = ' stroke-dasharray="7 6"' if dashed else ""
        out.append(f'<line x1="{x}" y1="{yy}" x2="{x + 50}" y2="{yy}" '
                   f'stroke="{t[key]}" stroke-width="3"{dash}/>')
        out.append(f'<text x="{x + 64}" y="{yy + 6}" font-family="{FONT}" '
                   f'font-size="{EDGE_PX}" fill="{t["text"]}">'
                   f'{_esc(text)}</text>')
    return "".join(out)


def _renewal_note(t):
    """Render the one-line reminder that the CNAME has to stay."""
    x, y = _r("route53")[0], _r("route53")[1] - 12
    return (f'<text x="{_r("route53")[2]}" y="{y}" text-anchor="end" '
            f'font-family="{FONT}" font-size="{EDGE_PX}" font-weight="600" '
            f'fill="{t["text"]}">keep the CNAME: ACM renews with it</text>')


def build_architecture(t):
    """Build the whole diagram for one theme.

    Args:
        t: Theme colour map.

    Returns:
        A complete SVG document as a string.
    """
    out = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{AW}" '
           f'height="{AH}" viewBox="0 0 {AW} {AH}" role="img" '
           f'aria-label="You add two records to the Route 53 zone: '
           f'alb-acm pointing at the ALB, and the ACM validation CNAME. '
           f'ACM looks the CNAME up and issues the certificate, and you '
           f'swap it onto the ALB HTTPS listener in place of the '
           f'self-signed certificate it started with. A browser looks up '
           f'the name in Route 53, connects to the ALB over HTTPS on 443 '
           f'(port 80 redirects to HTTPS), and the ALB forwards over HTTPS '
           f'to an NGINX backend in a private subnet, which uses its own '
           f'ten-year self-signed certificate and reaches out through a '
           f'NAT gateway.">', "<defs>"]
    # One marker per edge: a shared marker cannot carry per-edge colour.
    for eid, spec in EDGES.items():
        out.append(
            f'<marker id="a_{eid}" viewBox="0 0 10 10" refX="9" refY="5" '
            f'markerWidth="5" markerHeight="5" orient="auto-start-reverse">'
            f'<path d="M0,0 L10,5 L0,10 z" fill="{t[spec[1]]}"/></marker>')
    out.append("</defs>")
    out.append(f'<rect width="{AW}" height="{AH}" fill="{t["bg"]}"/>')

    out.append(_box(AWS_BOX, "AWS · us-east-1", t))
    out.append(_legend(t))
    out.append(_renewal_note(t))

    for eid in EDGES:
        out.append(edge_svg(eid, t))
    for nid in NODES:
        out.append(node_svg(nid, t))
    out.append("</svg>")
    return "".join(out)


def main():
    """Write architecture-light.svg and architecture-dark.svg here."""
    for name, theme in THEMES.items():
        path = os.path.join(HERE, f"architecture-{name}.svg")
        with open(path, "w", encoding="utf-8") as fh:
            fh.write(build_architecture(theme))
        print(f"  architecture-{name}.svg")


if __name__ == "__main__":
    main()
