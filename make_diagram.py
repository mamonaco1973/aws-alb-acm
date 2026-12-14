#!/usr/bin/env python3
"""Generate the README architecture diagram, one SVG per colour scheme.

Two files rather than one self-switching file: GitHub strips <style> blocks
from inline SVG, so a `prefers-color-scheme` media query inside the document
is silently dropped. The README pairs them with <picture>, which GitHub does
honour.

  architecture-{light,dark}.svg — the workstation's handshakes with the
                                  ALB and the NLB (443 classic, 8443
                                  post-quantum on each),
                                  their ACM certificate and S3 handshake logs,
                                  the NGINX backend and its NAT gateway. Edge
                                  colour shows the key exchange negotiated.

Run:  python make_diagram.py
"""

import os

HERE = os.path.dirname(os.path.abspath(__file__))

FONT = "-apple-system, BlinkMacSystemFont, Segoe UI, Helvetica, Arial, sans-serif"

THEMES = {
    "dark": {
        "bg": "#0d1117", "panel": "#161b22", "text": "#e6edf3",
        "muted": "#8b949e", "line": "#58a6ff", "rule": "#30363d",
        "purple": "#c39be8", "green": "#3fb950", "blue": "#58a6ff",
        "amber": "#f2c163", "red": "#ff7b72", "navy": "#c8d6e8",
        "pink": "#f778ba",
    },
    "light": {
        "bg": "#ffffff", "panel": "#f6f8fa", "text": "#1f2328",
        "muted": "#59636e", "line": "#0969da", "rule": "#d1d9e0",
        "purple": "#8250df", "green": "#1a7f37", "blue": "#0969da",
        "amber": "#9a6700", "red": "#cf222e", "navy": "#475467",
        "pink": "#bf3989",
    },
}

# Lucide icon paths, on a 24-unit grid.
ICONS = {
    "globe": ['<circle cx="12" cy="12" r="10"/>',
              '<path d="M12 2a14.5 14.5 0 0 0 0 20 14.5 14.5 0 0 0 0-20"/>',
              '<path d="M2 12h20"/>'],
    "signpost": ['<path d="M12 13v8"/>', '<path d="M12 3v3"/>',
                 '<path d="M18 6a2 2 0 0 1 1.387.56l2.307 2.22a1 1 0 0 1 0 '
                 '1.44l-2.307 2.22A2 2 0 0 1 18 13H6a2 2 0 0 1-1.387-.56l-2.306'
                 '-2.22a1 1 0 0 1 0-1.44l2.306-2.22A2 2 0 0 1 6 6z"/>'],
    "lock": ['<rect width="18" height="11" x="3" y="11" rx="2" ry="2"/>',
             '<path d="M7 11V7a5 5 0 0 1 10 0v4"/>'],
    "server": ['<rect width="20" height="8" x="2" y="2" rx="2" ry="2"/>',
               '<rect width="20" height="8" x="2" y="14" rx="2" ry="2"/>',
               '<line x1="6" x2="6.01" y1="6" y2="6"/>',
               '<line x1="6" x2="6.01" y1="18" y2="18"/>'],
    "refresh": ['<path d="M3 12a9 9 0 0 1 9-9 9.75 9.75 0 0 1 6.74 2.74L21 8"/>',
                '<path d="M21 3v5h-5"/>',
                '<path d="M21 12a9 9 0 0 1-9 9 9.75 9.75 0 0 1-6.74-2.74L3 16"/>',
                '<path d="M8 16H3v5"/>'],
    "badge": ['<path d="M3.85 8.62a4 4 0 0 1 4.78-4.77 4 4 0 0 1 6.74 0 4 4 0 '
              '0 1 4.78 4.78 4 4 0 0 1 0 6.74 4 4 0 0 1-4.77 4.78 4 4 0 0 '
              '1-6.75 0 4 4 0 0 1-4.78-4.77 4 4 0 0 1 0-6.76Z"/>',
              '<path d="m9 12 2 2 4-4"/>'],
    "key": ['<path d="m15.5 7.5 2.3 2.3a1 1 0 0 0 1.4 0l2.1-2.1a1 1 0 0 0 '
            '0-1.4L19 4"/>', '<path d="m21 2-9.6 9.6"/>',
            '<circle cx="7.5" cy="15.5" r="5.5"/>'],
    "split": ['<path d="M16 3h5v5"/>', '<path d="M8 3H3v5"/>',
              '<path d="M12 22v-8.3a4 4 0 0 0-1.172-2.872L3 3"/>',
              '<path d="m15 9 6-6"/>'],
    "network": ['<rect x="16" y="16" width="6" height="6" rx="1"/>',
                '<rect x="2" y="16" width="6" height="6" rx="1"/>',
                '<rect x="9" y="2" width="6" height="6" rx="1"/>',
                '<path d="M5 16v-3a1 1 0 0 1 1-1h12a1 1 0 0 1 1 1v3"/>',
                '<path d="M12 12V8"/>'],
    "files": ['<path d="M20 7h-3a2 2 0 0 1-2-2V2"/>',
              '<path d="M9 18a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h7l4 4v10a2 2 0 0 '
              '1-2 2Z"/>', '<path d="M3 7.6v12.8A1.6 1.6 0 0 0 4.6 22h9.8"/>'],
}


def _esc(s):
    return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


# ==============================================================================
# Layout
# ==============================================================================
#
# Edge colour carries the key exchange: amber is classical (X25519), green
# is hybrid post-quantum (X25519MLKEM768). Dashed edges are DNS, the
# certificate and the logs.
# ==============================================================================

AW, AH = 1860, 900
NH = 96                                    # node height
TITLE_PX, SUB_PX, EDGE_PX = 24, 16, 16

AWS_BOX = (380, 30, 1440, 840)             # x, y, w, h

# id: (x, y, width, colour key, icon, title, subtitle)
NODES = {
    "client":  (40, 465, 300, "purple", "globe", "Workstation",
                "OpenSSL 3.5 · validate.sh"),
    "route53": (470, 70, 530, "navy", "signpost", "Route 53",
                "pq-alb + pq-nlb aliases · validation CNAMEs"),
    "alb":     (470, 290, 530, "blue", "split", "ALB :443 · :8443",
                "classic policy · post-quantum policy"),
    "s3":      (470, 465, 255, "pink", "files", "S3 logs",
                "tls_keyexchange"),
    "acm":     (745, 465, 255, "blue", "badge", "ACM cert",
                "RSA · DNS-validated"),
    "nlb":     (470, 640, 530, "amber", "network", "NLB :443 · :8443",
                "classic policy · post-quantum policy"),
    "backend": (1320, 460, 460, "green", "server", "NGINX :443 · :8443",
                "Ubuntu 26.04 · OpenSSL 3.5 · private"),
    "nat":     (1320, 760, 460, "navy", "network", "NAT gateway",
                "public subnet · outbound only"),
}


def _r(nid):
    """Return (left, top, right, bottom, centre-x, centre-y) for a node."""
    x, y, w = NODES[nid][0], NODES[nid][1], NODES[nid][2]
    return x, y, x + w, y + NH, x + w / 2, y + NH / 2


_CL_T, _CL_B, _CL_R = _r("client")[1], _r("client")[3], _r("client")[2]
_LB_L, _LB_R = _r("alb")[0] - 5, _r("alb")[2]
_BK_L, _BK_B = _r("backend")[0] - 5, _r("backend")[3] + 5
_LBL_X = 362                               # client edge labels, left of AWS

# id: (path, colour key, label, label_x, label_y, anchor, dashed)
EDGES = {
    # Workstation: DNS, then one handshake per listener.
    "e_dns":   (f"M80,{_CL_T} V118 H{_r('route53')[0] - 5}", "navy",
                "DNS lookup", 92, 108, "start", True),
    "e_alb1":  (f"M150,{_CL_T} V315 H{_LB_L}", "amber", ":443",
                _LBL_X, 307, "end", False),
    "e_alb2":  (f"M250,{_CL_T} V360 H{_LB_L}", "green", ":8443",
                _LBL_X, 352, "end", False),
    "e_nlb1":  (f"M260,{_CL_B} V660 H{_LB_L}", "amber", ":443",
                _LBL_X, 652, "end", False),
    "e_nlb2":  (f"M190,{_CL_B} V690 H{_LB_L}", "green", ":8443",
                _LBL_X, 682, "end", False),
    "e_logsh": (f"M{_r('s3')[0]},{_r('s3')[5]} H{_CL_R + 5}", "pink",
                "logs.sh", (_CL_R + _r('s3')[0]) / 2, _r("s3")[5] - 10,
                "middle", True),
    # Load balancers: logs and certificate.
    "e_alblog": (f"M560,{_r('alb')[3]} V{_r('s3')[1] - 5}", "pink",
                 "connection logs", 572, 433, "start", True),
    "e_nlblog": (f"M560,{_r('nlb')[1]} V{_r('s3')[3] + 5}", "pink",
                 "access logs", 572, 610, "start", True),
    "e_certa":  (f"M{_r('acm')[4]},{_r('acm')[1]} V{_r('alb')[3] + 5}",
                 "blue", "", 0, 0, "start", True),
    "e_certn":  (f"M{_r('acm')[4]},{_r('acm')[3]} V{_r('nlb')[1] - 5}",
                 "blue", "", 0, 0, "start", True),
    # ALB to backend: classical to :443 (the backend allows nothing else
    # there), ML-KEM to :8443.
    "e_ab1":   (f"M{_LB_R},315 H1160 V474 H{_BK_L}", "amber", "→ :443",
                1012, 307, "start", False),
    "e_ab2":   (f"M{_LB_R},360 H1140 V494 H{_BK_L}", "green", "→ :8443",
                1012, 352, "start", False),
    # NLB to backend: the same, and it also follows the listener's policy.
    "e_nb1":   (f"M{_LB_R},660 H1380 V{_BK_B}", "amber", "→ :443",
                1012, 652, "start", False),
    "e_nb2":   (f"M{_LB_R},690 H1460 V{_BK_B}", "green", "→ :8443",
                1012, 682, "start", False),
    "e_nat":   (f"M1720,{_r('backend')[3]} V{_r('nat')[1] - 5}", "navy",
                "apt + SSM", 1732, 668, "start", True),
}


def node_svg(nid, t):
    """Render one service box: rounded panel, icon, title, subtitle."""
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
        f'font-size="{TITLE_PX}" font-weight="600" fill="{t["text"]}">{title}</text>',
        f'<text x="{tx}" y="{y + NH/2 + 22}" font-family="{FONT}" '
        f'font-size="{SUB_PX}" fill="{t["muted"]}">{_esc(sub)}</text>',
    ])


def edge_svg(eid, t):
    """Render one arrow plus its label."""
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


def _box(box, label, t, dashed):
    x, y, w, h = box
    dash = ' stroke-dasharray="10 8"' if dashed else ""
    return (f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="14" '
            f'fill="none" stroke="{t["rule"]}" stroke-width="2"{dash}/>'
            f'<text x="{x + 20}" y="{y + 30}" font-family="{FONT}" '
            f'font-size="18" font-weight="600" fill="{t["muted"]}">'
            f'{_esc(label)}</text>')


def _legend(t):
    """Key: what the edge colours and dashes mean."""
    x, y = 1100, 80
    rows = [("amber", False, "classical key exchange (X25519)"),
            ("green", False, "hybrid post-quantum (X25519MLKEM768)"),
            ("muted", True, "DNS, certificate, logs")]
    out = []
    for i, (key, dashed, text) in enumerate(rows):
        yy = y + i * 32
        dash = ' stroke-dasharray="7 6"' if dashed else ""
        out.append(f'<line x1="{x}" y1="{yy}" x2="{x + 50}" y2="{yy}" '
                   f'stroke="{t[key]}" stroke-width="3"{dash}/>')
        out.append(f'<text x="{x + 64}" y="{yy + 6}" font-family="{FONT}" '
                   f'font-size="{EDGE_PX}" fill="{t["text"]}">{_esc(text)}</text>')
    return "".join(out)


def build_architecture(t):
    out = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{AW}" height="{AH}" '
           f'viewBox="0 0 {AW} {AH}" role="img" '
           f'aria-label="A workstation with OpenSSL 3.5 connects to an ALB on '
           f'443 (classic policy, X25519) and 8443 (post-quantum policy, '
           f'X25519MLKEM768), and to an NLB on the same two ports. Both load '
           f'balancers use one ACM certificate and log each handshake key '
           f'exchange to S3. Both load balancers reach the NGINX backend '
           f'with X25519 on 443, where it offers only classical groups, and '
           f'with ML-KEM on 8443.">', "<defs>"]
    # One marker per edge: a shared marker cannot carry per-edge colour.
    for eid, spec in EDGES.items():
        out.append(
            f'<marker id="a_{eid}" viewBox="0 0 10 10" refX="9" refY="5" '
            f'markerWidth="5" markerHeight="5" orient="auto-start-reverse">'
            f'<path d="M0,0 L10,5 L0,10 z" fill="{t[spec[1]]}"/></marker>')
    out.append("</defs>")
    out.append(f'<rect width="{AW}" height="{AH}" fill="{t["bg"]}"/>')

    out.append(_box(AWS_BOX, "AWS · us-east-1 · LBs and NAT public, backend private", t, dashed=True))
    out.append(_legend(t))
    # Why the ALB's :443 hop is classical, above the backend.
    bx, by = _r("backend")[0], _r("backend")[1]
    out.append(f'<text x="{bx}" y="{by - 14}" font-family="{FONT}" '
               f'font-size="{EDGE_PX}" font-weight="600" fill="{t["text"]}">'
               f':443 offers classical groups only, :8443 adds ML-KEM</text>')

    for eid in EDGES:
        out.append(edge_svg(eid, t))
    for nid in NODES:
        out.append(node_svg(nid, t))
    out.append("</svg>")
    return "".join(out)


def main():
    for name, theme in THEMES.items():
        path = os.path.join(HERE, f"architecture-{name}.svg")
        with open(path, "w", encoding="utf-8") as fh:
            fh.write(build_architecture(theme))
        print(f"  architecture-{name}.svg")


if __name__ == "__main__":
    main()
