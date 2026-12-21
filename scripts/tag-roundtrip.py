#!/usr/bin/env python3
"""Confere a gravação de tags do Clave em CÓPIAS de arquivos reais.

Uso: scripts/tag-roundtrip.py <pasta> [limite por formato] [saida.csv]

Para cada arquivo: copia para uma pasta temporária, grava comentário, tom e BPM com `clave-cli gravar`,
e confere com o ffmpeg/ffprobe (ferramentas independentes do Clave) que o áudio decodificado é o mesmo,
que as tags novas estão lá e que as antigas continuam. A pasta de origem nunca é alterada.
"""
import csv, hashlib, json, os, shutil, subprocess, sys, tempfile, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CLI = os.path.join(ROOT, '.build', 'release', 'clave-cli')
FFMPEG = shutil.which('ffmpeg') or '/opt/homebrew/bin/ffmpeg'
FFPROBE = shutil.which('ffprobe') or '/opt/homebrew/bin/ffprobe'
EXTENSIONS = ['.mp3', '.wav', '.aif', '.aiff', '.flac', '.m4a']
# Campos que a gravação muda de propósito, com os nomes que o ffprobe dá a eles em cada formato.
CHANGED = {'comment', 'tkey', 'initialkey', 'initial_key', 'key', 'tbpm', 'bpm', 'tmpo', 'description', 'tempo'}


def audio_md5(path):
    """MD5 do áudio decodificado pelo ffmpeg."""
    p = subprocess.run([FFMPEG, '-v', 'error', '-i', path, '-map', '0:a:0', '-f', 'md5', '-'],
                       capture_output=True, text=True, timeout=900)
    out = p.stdout.strip()
    return out if p.returncode == 0 and out.startswith('MD5=') else None


def probe_tags(path):
    p = subprocess.run([FFPROBE, '-v', 'error', '-show_entries', 'format_tags', '-of', 'json', path],
                       capture_output=True, text=True, timeout=120)
    try:
        return {k.lower(): v for k, v in json.loads(p.stdout).get('format', {}).get('tags', {}).items()}
    except Exception:
        return {}


def system_tags(path):
    """Título, artista e álbum como o leitor da Apple (o da importação do Clave) enxerga."""
    p = subprocess.run([CLI, 'sistema', path], capture_output=True, text=True, timeout=120)
    try:
        return json.loads(p.stdout)
    except Exception:
        return {}


def sha(path):
    h = hashlib.sha256()
    with open(path, 'rb') as f:
        for block in iter(lambda: f.read(1 << 20), b''):
            h.update(block)
    return h.hexdigest()


def sample(folder, limit):
    found = {ext: [] for ext in EXTENSIONS}
    for base, _, names in os.walk(folder):
        for name in names:
            ext = os.path.splitext(name)[1].lower()
            if ext in found and not name.startswith('.'):
                found[ext].append(os.path.join(base, name))
    chosen = []
    for ext in EXTENSIONS:
        files = sorted(found[ext])
        if len(files) > limit:
            step = len(files) / limit
            files = [files[int(i * step)] for i in range(limit)]
        chosen += files
    return chosen


def check(source, work):
    row = {'arquivo': source, 'formato': os.path.splitext(source)[1].lower()[1:], 'resultado': '', 'audio_igual': '',
           'tags_novas': '', 'tags_antigas_mantidas': '', 'perdidas': '', 'sistema_ve_igual': '', 'mensagem': '', 'segundos': ''}
    copy = os.path.join(work, 'faixa' + os.path.splitext(source)[1].lower())
    shutil.copyfile(source, copy)
    started = time.time()
    try:
        before_md5 = audio_md5(copy)
        before_tags = probe_tags(copy)
        before_sha = sha(copy)
        before_system = system_tags(copy)
        p = subprocess.run([CLI, 'gravar', copy, '--comentario', '6A - Energy 6', '--tom', '6A', '--bpm', '124'],
                           capture_output=True, text=True, timeout=900)
        row['segundos'] = round(time.time() - started, 2)
        leftovers = [n for n in os.listdir(work) if '.clave-' in n]
        if p.returncode != 0:
            row['resultado'] = 'recusado'
            row['mensagem'] = p.stderr.strip()
            row['audio_igual'] = 'intacto' if sha(copy) == before_sha and not leftovers else 'ALTERADO'
            return row
        row['resultado'] = 'gravado'
        after_md5 = audio_md5(copy)
        after_tags = probe_tags(copy)
        if before_md5 is None:
            row['audio_igual'] = 'ffmpeg não leu o original'
        else:
            row['audio_igual'] = 'sim' if after_md5 == before_md5 else 'NAO'
        values = [str(v) for v in after_tags.values()]
        has_comment = any(v == '6A - Energy 6' for v in values)
        has_key = any(v == '6A' for v in values)
        has_bpm = any(v.startswith('124') for v in values)
        if not (has_comment and has_key and has_bpm):
            # O ffprobe não mostra o BPM do M4A e, no AIFF, mostra a anotação antiga no lugar do comentário.
            # Nesses casos quem confere é o leitor do Spotlight, da Apple.
            spotlight = subprocess.run(['mdimport', '-t', '-d2', copy], capture_output=True, text=True, timeout=120)
            seen = spotlight.stdout + spotlight.stderr
            has_comment = has_comment or 'kMDItemComment = "6A - Energy 6"' in seen
            has_key = has_key or 'kMDItemKeySignature = 6A' in seen
            has_bpm = has_bpm or 'kMDItemTempo = 124' in seen
        new_ok = has_comment and has_key and has_bpm
        row['tags_novas'] = 'sim' if new_ok else 'NAO'
        lost = [k for k, v in before_tags.items() if k not in CHANGED and after_tags.get(k) != v]
        row['tags_antigas_mantidas'] = 'sim' if not lost else 'NAO'
        after_system = system_tags(copy)
        hidden = [k for k, v in before_system.items() if v and after_system.get(k) != v]
        row['sistema_ve_igual'] = 'sim' if not hidden else 'NAO: ' + ' '.join(sorted(hidden))
        row['perdidas'] = ' '.join(sorted(lost))
        if leftovers:
            row['mensagem'] = 'sobrou arquivo temporário'
        return row
    except Exception as error:
        row['resultado'] = 'erro do teste'
        row['mensagem'] = str(error)
        return row
    finally:
        for name in os.listdir(work):
            os.remove(os.path.join(work, name))


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    folder = sys.argv[1]
    limit = int(sys.argv[2]) if len(sys.argv) > 2 else 50
    output = sys.argv[3] if len(sys.argv) > 3 else os.path.join(ROOT, 'build', 'tags-roundtrip.csv')
    files = sample(folder, limit)
    work = tempfile.mkdtemp(prefix='clave-roundtrip-')
    rows = []
    try:
        for index, source in enumerate(files):
            rows.append(check(source, work))
            if (index + 1) % 20 == 0:
                print(f'{index + 1}/{len(files)}', flush=True)
    finally:
        shutil.rmtree(work, ignore_errors=True)
    os.makedirs(os.path.dirname(output), exist_ok=True)
    with open(output, 'w', newline='') as f:
        writer = csv.DictWriter(f, fieldnames=list(rows[0].keys()) if rows else ['arquivo'])
        writer.writeheader()
        writer.writerows(rows)
    by_format = {}
    for row in rows:
        stats = by_format.setdefault(row['formato'], {'total': 0, 'gravado': 0, 'recusado': 0, 'audio_diferente': 0,
                                                      'sem_tags_novas': 0, 'perdeu_tag': 0, 'sistema_deixou_de_ver': 0,
                                                      'original_alterado': 0})
        stats['total'] += 1
        if row['resultado'] == 'gravado':
            stats['gravado'] += 1
            stats['audio_diferente'] += row['audio_igual'] == 'NAO'
            stats['sem_tags_novas'] += row['tags_novas'] == 'NAO'
            stats['perdeu_tag'] += row['tags_antigas_mantidas'] == 'NAO'
            stats['sistema_deixou_de_ver'] += row['sistema_ve_igual'].startswith('NAO')
        else:
            stats['recusado'] += 1
            stats['original_alterado'] += row['audio_igual'] == 'ALTERADO'
    for name, stats in sorted(by_format.items()):
        print(name, stats)
    reasons = {}
    for row in rows:
        if row['resultado'] != 'gravado':
            reasons[row['mensagem']] = reasons.get(row['mensagem'], 0) + 1
    for reason, count in sorted(reasons.items(), key=lambda item: -item[1]):
        print(f'  {count} × {reason}')
    print('csv:', output)


if __name__ == '__main__':
    main()
