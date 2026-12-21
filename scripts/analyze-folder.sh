#!/bin/bash
# Analisa todos os arquivos de áudio das pastas dadas com o clave-cli e grava um CSV.
# Uso: scripts/analyze-folder.sh <pasta> [<pasta>...]
# Saída: build/analise.csv (nome, duração, BPM, tom, energia, cues, segundos gastos, erro)
set -uo pipefail
cd "$(dirname "$0")/.."
ROOT=$(pwd)

if [ "$#" -eq 0 ]; then
    echo "Uso: scripts/analyze-folder.sh <pasta> [<pasta>...]" >&2
    exit 1
fi

swift build -c release --product clave-cli >/dev/null 2>&1 || { echo "Não consegui compilar o clave-cli." >&2; exit 1; }
mkdir -p build

/usr/bin/python3 - "$ROOT/.build/release/clave-cli" "$ROOT/build/analise.csv" "$@" <<'PY'
import csv, json, os, subprocess, sys, time

cli, out_path, folders = sys.argv[1], sys.argv[2], sys.argv[3:]
extensions = {".mp3", ".wav", ".aif", ".aiff", ".m4a", ".flac"}

files = []
for folder in folders:
    folder = os.path.expanduser(folder)
    if os.path.isfile(folder):
        files.append(folder)
        continue
    for base, dirs, names in os.walk(folder):
        dirs[:] = [d for d in dirs if not d.startswith(".")]
        for name in sorted(names):
            if not name.startswith(".") and os.path.splitext(name)[1].lower() in extensions:
                files.append(os.path.join(base, name))

rows = []
for index, path in enumerate(files, 1):
    started = time.time()
    row = {"arquivo": path, "duracao": "", "bpm": "", "tom": "", "nome_tom": "", "energia": "",
           "cues": "", "trechos": "", "segundos": "", "erro": ""}
    try:
        result = subprocess.run([cli, path], capture_output=True, text=True, timeout=300)
        row["segundos"] = round(time.time() - started, 2)
        if result.returncode != 0:
            row["erro"] = result.stderr.strip() or "saiu com erro"
        else:
            data = json.loads(result.stdout)
            row["duracao"] = round(data["fileDuration"], 1)
            row["bpm"] = (data.get("tempo") or {}).get("bpm", "")
            row["tom"] = data.get("keyCode", "")
            row["nome_tom"] = data.get("keyName", "")
            row["energia"] = data.get("energy") if data.get("energy") is not None else ""
            row["cues"] = len(data["cues"])
            row["trechos"] = " ".join(str(e) for e in data["segmentEnergies"])
    except subprocess.TimeoutExpired:
        row["segundos"] = round(time.time() - started, 2)
        row["erro"] = "passou de 5 minutos"
    except Exception as error:
        row["erro"] = f"falha ao ler o resultado: {error}"
    rows.append(row)
    print(f"[{index}/{len(files)}] {os.path.basename(path)[:60]}", file=sys.stderr)

with open(out_path, "w", newline="") as handle:
    writer = csv.DictWriter(handle, fieldnames=list(rows[0].keys()) if rows else ["arquivo"])
    writer.writeheader()
    writer.writerows(rows)

errors = [r for r in rows if r["erro"]]
print(f"{len(rows)} arquivos, {len(errors)} com erro. Resultado em {out_path}")
PY
