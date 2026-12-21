#!/usr/bin/python3
"""Mede o acerto de tom e BPM do Clave contra o que já está gravado nas etiquetas das músicas.

Uso:  scripts/measure-accuracy.py <pasta ou arquivo com lista de caminhos> [--saida build/precisao.csv]

O "gabarito" são as etiquetas de tom e BPM que outros programas gravaram nos arquivos
(Mixed In Key, Traktor, Beatport, rekordbox…). Não é verdade absoluta: esses programas também erram.
Só entram músicas com 60 segundos ou mais, e cópias da mesma música contam uma vez.
"""
import collections
import concurrent.futures
import csv
import json
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CLI = os.path.join(ROOT, ".build", "release", "clave-cli")
FFPROBE = "/opt/homebrew/bin/ffprobe"
EXTENSIONS = {".mp3", ".wav", ".aif", ".aiff", ".m4a", ".flac"}
NOTES = {"C": 0, "C#": 1, "DB": 1, "D": 2, "D#": 3, "EB": 3, "E": 4, "F": 5, "F#": 6, "GB": 6,
         "G": 7, "G#": 8, "AB": 8, "A": 9, "A#": 10, "BB": 10, "B": 11}
NAMES = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]


def wheel(tonic, minor):
    """(tônica, menor?) -> código da roda, ex.: (9, True) -> '8A'."""
    major = (tonic + 3) % 12 if minor else tonic
    return f"{((major * 7) % 12 + 7) % 12 + 1}{'A' if minor else 'B'}"


def from_wheel(number, minor):
    major = ((number - 8) * 7) % 12
    return ((major + 9) % 12 if minor else major), minor


def parse_key(text):
    """Entende '8A', '08A', '11m' / '11d' (Open Key), 'G#m', 'Abm', 'A', 'F# min', 'Dbmaj'. Devolve (tônica, menor?) ou None."""
    t = text.strip().replace("♯", "#").replace("♭", "b")
    m = re.fullmatch(r"0?(\d{1,2})\s*([ABab])", t)
    if m and 1 <= int(m[1]) <= 12:
        return from_wheel(int(m[1]), m[2].upper() == "A")
    m = re.fullmatch(r"0?(\d{1,2})\s*([mdMD])", t)
    if m and 1 <= int(m[1]) <= 12:           # Open Key: 1m = Lá menor = 8A
        return from_wheel((int(m[1]) + 6) % 12 + 1, m[2].lower() == "m")
    m = re.fullmatch(r"([A-Ga-g])\s*([#b]?)\s*(m|min|minor|maj|major|M)?", t)
    if m:
        note = (m[1].upper() + m[2]).upper()
        if note in NOTES:
            return NOTES[note], m[3] in ("m", "min", "minor")
    return None


def relation(expected, got):
    """Como o tom achado se compara com o da etiqueta."""
    (et, em), (gt, gm) = expected, got
    if (et, em) == (gt, gm):
        return "igual"
    if em == gm and (gt - et) % 12 in (5, 7):
        return "vizinho"            # uma casa ao lado na roda (quinta)
    if em != gm and (gt + 3) % 12 == et and gm:
        return "relativo"           # etiqueta maior, achado o menor relativo
    if em != gm and (et + 3) % 12 == gt and em:
        return "relativo"           # etiqueta menor, achado o maior relativo
    if et == gt:
        return "mesma tonica"       # Lá maior x Lá menor
    return "outro"


def read_tags(path):
    try:
        r = subprocess.run([FFPROBE, "-v", "quiet", "-show_entries", "format=duration:format_tags", "-of", "json", path],
                           capture_output=True, text=True, timeout=30)
        fmt = json.loads(r.stdout or "{}").get("format", {})
    except Exception:
        return None
    tags = {k.lower(): str(v) for k, v in (fmt.get("tags") or {}).items()}
    key_text = tags.get("tkey") or tags.get("initialkey") or tags.get("initial_key") or tags.get("key") or ""
    bpm_text = tags.get("tbpm") or tags.get("bpm") or tags.get("tempo") or ""
    try:
        bpm = float(bpm_text.replace(",", "."))
    except ValueError:
        bpm = None
    if bpm is not None and not 40 <= bpm <= 250:
        bpm = None
    return {"path": path, "duration": float(fmt.get("duration") or 0), "key_text": key_text.strip(),
            "key": parse_key(key_text) if key_text else None, "bpm": bpm,
            "wheel_style": bool(re.fullmatch(r"0?\d{1,2}\s*[ABab]", key_text.strip())),
            "size": os.path.getsize(path) if os.path.exists(path) else 0}


def analyze(item):
    try:
        r = subprocess.run([CLI, item["path"]], capture_output=True, text=True, timeout=600)
        if r.returncode != 0:
            return item, None, r.stderr.strip()
        return item, json.loads(r.stdout), ""
    except Exception as error:
        return item, None, str(error)


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    out_path = os.path.join(ROOT, "build", "precisao.csv")
    if "--saida" in sys.argv:
        out_path = sys.argv[sys.argv.index("--saida") + 1]
        args = [a for a in args if a != out_path]
    if not args:
        sys.exit(__doc__)
    source = os.path.expanduser(args[0])
    if os.path.isdir(source):
        paths = [os.path.join(b, n) for b, _, ns in os.walk(source) for n in ns
                 if not n.startswith(".") and os.path.splitext(n)[1].lower() in EXTENSIONS]
    else:
        paths = [line.rstrip("\n") for line in open(source) if line.strip()]
    if not os.path.exists(CLI):
        sys.exit("Compile antes: swift build -c release --product clave-cli")

    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        tagged = [t for t in pool.map(read_tags, paths) if t]
    labeled, seen = [], set()
    for t in sorted(tagged, key=lambda x: x["path"]):
        if t["duration"] < 60 or (t["key"] is None and t["bpm"] is None):
            continue
        identity = (round(t["duration"], 1), t["size"])
        if identity in seen:
            continue
        seen.add(identity)
        labeled.append(t)
    print(f"arquivos lidos: {len(tagged)} | músicas com etiqueta de tom ou BPM, 60 s ou mais, sem cópias: {len(labeled)}", file=sys.stderr)

    rows = []
    with concurrent.futures.ThreadPoolExecutor(3) as pool:
        for index, (item, data, error) in enumerate(pool.map(analyze, labeled), 1):
            row = {"arquivo": os.path.basename(item["path"]), "duracao": round(item["duration"]),
                   "tom_etiqueta": wheel(*item["key"]) if item["key"] else "", "tom_etiqueta_texto": item["key_text"],
                   "bpm_etiqueta": item["bpm"] or "", "tom_clave": "", "bpm_clave": "", "relacao_tom": "",
                   "bpm_confere": "", "estilo_roda": "sim" if item["wheel_style"] else "", "erro": error}
            if data:
                key = (data.get("key") or {}).get("key")
                found = (key["tonic"], key["isMinor"]) if key else None
                bpm = (data.get("tempo") or {}).get("bpm")
                row["tom_clave"] = wheel(*found) if found else ""
                row["bpm_clave"] = bpm if bpm is not None else ""
                if item["key"] and found:
                    row["relacao_tom"] = relation(item["key"], found)
                if item["bpm"] and bpm:
                    ratio = bpm / item["bpm"]
                    if abs(ratio - 1) <= 0.02:
                        row["bpm_confere"] = "igual"
                    elif abs(ratio - 2) <= 0.04 or abs(ratio - 0.5) <= 0.01:
                        row["bpm_confere"] = "dobro ou metade"
                    else:
                        row["bpm_confere"] = "diferente"
            rows.append(row)
            if index % 25 == 0:
                print(f"  {index}/{len(labeled)}", file=sys.stderr)

    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    with open(out_path, "w", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=list(rows[0].keys()) if rows else ["arquivo"])
        writer.writeheader()
        writer.writerows(rows)

    def report(title, subset):
        keys = [r for r in subset if r["relacao_tom"]]
        counts = collections.Counter(r["relacao_tom"] for r in keys)
        n = len(keys)
        if n:
            exact = counts["igual"]
            compatible = exact + counts["vizinho"] + counts["relativo"]
            print(f"{title} — TOM em {n} músicas: igual {exact} ({100 * exact / n:.0f}%) | "
                  f"igual ou compatível na roda {compatible} ({100 * compatible / n:.0f}%) | "
                  f"vizinho {counts['vizinho']} | relativo {counts['relativo']} | mesma tônica {counts['mesma tonica']} | outro {counts['outro']}")
        bpms = [r for r in subset if r["bpm_confere"]]
        counts = collections.Counter(r["bpm_confere"] for r in bpms)
        n = len(bpms)
        if n:
            print(f"{title} — BPM em {n} músicas: igual {counts['igual']} ({100 * counts['igual'] / n:.0f}%) | "
                  f"dobro ou metade {counts['dobro ou metade']} | diferente {counts['diferente']}")

    errors = [r for r in rows if r["erro"]]
    print(f"analisadas: {len(rows)} | com erro: {len(errors)} | resultado em {out_path}")
    report("TODAS", rows)
    report("ETIQUETA NO ESTILO DA RODA (8A)", [r for r in rows if r["estilo_roda"]])
    report("OUTRAS ETIQUETAS", [r for r in rows if not r["estilo_roda"]])


if __name__ == "__main__":
    main()
