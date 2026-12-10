"""Draws message-flow (ladder) diagrams for Scenario B: registration, PDU session, user-plane packet flow.
Messages and times come from docs/step2_analysis.md section 2 and 4 (times in ms after the InitialUEMessage).
Usage: python flow_diagrams.py [output_dir]   (default ../docs)
"""
import sys
from pathlib import Path
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

OUT = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent / "docs"
COL = {"radio": "#7a7a7a", "n2": "#1f77b4", "sbi": "#2ca02c", "n4": "#d95f02", "n3": "#9467bd", "n6": "#8c564b"}
LABEL = {"radio": "radio (simulated)", "n2": "N2 NGAP/NAS (SCTP)", "sbi": "SBI HTTP/2", "n4": "N4 PFCP",
         "n3": "N3 GTP-U", "n6": "N6 plain IP"}


def ladder(name, title, actors, msgs, note=None):
    n = len(actors)
    xs = {a: i for i, a in enumerate(actors)}
    h = 1.1 + 0.6 * len(msgs)
    fig, ax = plt.subplots(figsize=(2.6 * n + 1.6, h))
    top = len(msgs) + 0.6
    for a, x in xs.items():
        ax.plot([x, x], [0, top], color="#bbbbbb", lw=1.2, zorder=0)
        ax.text(x, top + 0.25, a, ha="center", va="bottom", fontsize=11, fontweight="bold",
                bbox=dict(boxstyle="round,pad=0.3", fc="#f2f2f2", ec="#888888"))
    used = set()
    for i, m in enumerate(msgs):
        y = top - 0.6 - i
        t, src, dst, text, kind = m[:5]
        dashed = len(m) > 5 and m[5] == "resp"
        c = COL[kind]
        used.add(kind)
        head, _, detail = text.partition("\n")
        if src == dst:
            ax.text(xs[src] + 0.08, y + 0.06, head, fontsize=8.5, va="center", ha="left", color=c, style="italic")
            ax.plot([xs[src]], [y], "o", color=c, ms=5)
            xm = xs[src] + 0.08
            if detail:
                ax.text(xm, y - 0.14, detail, fontsize=7.5, va="top", ha="left", color="#555555")
        else:
            ax.annotate("", xy=(xs[dst], y), xytext=(xs[src], y),
                        arrowprops=dict(arrowstyle="-|>", color=c, lw=1.6, linestyle="--" if dashed else "-"))
            mid = (xs[src] + xs[dst]) / 2
            ax.text(mid, y + 0.1, head, fontsize=8.5, ha="center", va="bottom", color="black",
                    bbox=dict(fc="white", ec="none", pad=0.6, alpha=0.9))
            if detail:
                ax.text(mid, y - 0.1, detail, fontsize=7.5, ha="center", va="top", color="#555555",
                        bbox=dict(fc="white", ec="none", pad=0.4, alpha=0.9))
        ax.text(-0.45, y, t, fontsize=8, ha="right", va="center", color="#444444")
    ax.text(-0.45, top + 0.25, "t (ms)", fontsize=8, ha="right", va="bottom", color="#444444")
    handles = [plt.Line2D([0], [0], color=COL[k], lw=2.5, label=LABEL[k]) for k in COL if k in used]
    if any(len(m) > 5 for m in msgs):
        handles.append(plt.Line2D([0], [0], color="black", lw=1.6, ls="--", label="response"))
    ax.legend(handles=handles, loc="lower center", bbox_to_anchor=(0.5, -0.12), ncol=len(handles), frameon=False,
              fontsize=8.5)
    ax.set_xlim(-1.3, n - 0.4)
    ax.set_ylim(-0.3, top + 1.0)
    ax.axis("off")
    ax.set_title(title, fontsize=13, fontweight="bold", loc="left")
    if note:
        fig.text(0.01, 0.005, note, fontsize=8, color="#555555", va="bottom")
    fig.savefig(OUT / name, dpi=170, bbox_inches="tight")
    plt.close(fig)
    print("wrote", OUT / name)


# ---------- 1. Registration (replies not drawn; SBI calls go through the SCP and are drawn source -> destination) ----------
# t = ms after InitialUEMessage. Request times: SBI capture; NAS times: N2 capture. Text after the line break is packet info.
Q = "sbi"
ladder("flow_registration.png", "Scenario B - UE registration",
       ["UE", "gNB", "AMF", "AUSF", "UDM", "PCF", "UDR", "MongoDB"],
       [
           ("0.0", "gNB", "AMF", "InitialUEMessage: Registration request\nSUCI null scheme, IMSI 999700000000001, PLMN 999/70", "n2"),
           ("0.8", "AMF", "AUSF", "POST nausf-auth ue-authentications", Q),
           ("2.5", "AUSF", "UDM", "POST nudm-ueau generate-auth-data", Q),
           ("3.1", "UDM", "UDR", "GET nudr-dr authentication-subscription", Q),
           ("3.7", "UDR", "MongoDB", "subscriber query\nTCP 27017", Q),
           ("5.8", "AMF", "UE", "Authentication request (via gNB)", "n2"),
           ("7.4", "UE", "AMF", "Authentication response", "n2"),
           ("7.6", "AMF", "AUSF", "PUT 5g-aka-confirmation", Q),
           ("8.1", "AUSF", "UDM", "POST nudm-ueau auth-events", Q),
           ("8.5", "UDM", "UDR", "PUT nudr-dr authentication-status", Q),
           ("11.5", "AMF", "UE", "Security mode command\nintegrity alg 2, ciphering EA0", "n2"),
           ("13.0", "UE", "AMF", "Security mode complete", "n2"),
           ("13.4", "AMF", "UDM", "PUT nudm-uecm amf-3gpp-access", Q),
           ("14.1", "UDM", "UDR", "PUT nudr-dr context-data", Q),
           ("15.8", "AMF", "UDM", "GET nudm-sdm am-data", Q),
           ("16.2", "UDM", "UDR", "GET nudr-dr am-data", Q),
           ("17.4", "AMF", "UDM", "GET nudm-sdm smf-select-data", Q),
           ("17.6", "UDM", "UDR", "GET nudr-dr smf-selection data", Q),
           ("18.6", "AMF", "UDM", "GET nudm-sdm ue-context-in-smf-data", Q),
           ("19.2", "AMF", "UDM", "POST nudm-sdm sdm-subscriptions", Q),
           ("20.0", "AMF", "PCF", "POST npcf-am-policy-control policies", Q),
           ("20.6", "PCF", "UDR", "GET nudr-dr policy-data am-data", Q),
           ("22.4", "AMF", "UE", "InitialContextSetupRequest: Registration accept (via gNB)", "n2"),
           ("226.4", "UE", "AMF", "Registration complete", "n2"),
       ])

# ---------- 2. PDU session (0.0 = UL NAS transport; times from the merged capture; "≈" = estimated from UE/SMF logs) ----------
ladder("flow_pdu_session.png", "Scenario B - PDU session establishment",
       ["UE", "gNB", "AMF", "SMF", "UDM", "PCF", "UPF"],
       [
           ("0.0", "UE", "AMF", "UL NAS: PDU session establishment request\nDNN internet, SST 1, IPv4", "n2"),
           ("0.8", "AMF", "SMF", "POST nsmf-pdusession sm-contexts", "sbi"),
           ("1.7", "SMF", "UDM", "GET nudm-sdm sm-data", "sbi"),
           ("4.1", "SMF", "PCF", "POST npcf-smpolicycontrol sm-policies", "sbi"),
           ("6.0", "SMF", "SMF", "allocates UE IP\n10.45.0.2, DNN internet", "sbi"),
           ("7.0", "SMF", "UPF", "PFCP Session Establishment Request\nUPF assigns UL TEID 0x7b00, N3 10.20.3.14", "n4"),
           ("7.8", "SMF", "AMF", "POST namf-comm n1-n2-messages\nN2 SM info", "sbi"),
           ("8.4", "AMF", "gNB", "PDUSessionResourceSetupRequest + PDU session accept\nUL TEID and UPF address for the gNB", "n2"),
           ("8.4", "gNB", "UE", "PDU session establishment accept", "n2"),
           ("10.0", "AMF", "SMF", "POST nsmf-pdusession sm-contexts modify", "sbi"),
           ("10.3", "SMF", "UPF", "PFCP Session Modification Request\ngNB assigns DL TEID 0x1, N3 10.20.3.10", "n4"),
           ("18.0", "UE", "UE", "uesimtun0 up with the allocated IP", "radio"),
       ])

# ---------- 3. User plane (0.0 = SYN leaving the UE; each hop uses the time of the same packet in its own capture) ----------
U, G, P, N = "UE (10.45.0.2)", "gNB (10.20.3.10)", "UPF (10.20.3.14)", "nginx (10.20.6.20)"
ladder("flow_user_plane.png", "Scenario B - HTTP GET hop by hop",
       [U, G, P, N],
       [
           ("0.0", U, G, "TCP SYN from uesimtun0\n10.45.0.2:36326 > 10.20.6.20:80", "radio"),
           ("0.3", G, P, "N3: GTP-U SYN (+44 B)\nouter 10.20.3.10 > 10.20.3.14, UDP 2152, TEID 0x7b00", "n3"),
           ("0.4", P, N, "N6: SYN without tunnel\nsame inner IPs, TTL-1; SYN/ACK and ACK follow", "n6"),
           ("0.7", U, G, "GET /\n95 B, inner IP", "radio"),
           ("0.9", G, P, "N3: GTP-U GET\nTEID 0x7b00", "n3"),
           ("0.9", P, N, "N6: GET, tunnel removed", "n6"),
           ("1.0", N, P, "N6: 200 OK\nheaders 239 B, body 896 B", "n6"),
           ("1.1", P, G, "N3: GTP-U 200 OK\nTEID 0x1", "n3"),
           ("1.3", G, U, "uesimtun0: 200 OK\ninner IP", "radio"),
           ("1.5", U, N, "FIN/ACK, FIN/ACK, final ACK at 2.3\nsame hop-by-hop path", "n6"),
       ])
