import os, re, subprocess, sys
base = os.path.dirname(os.path.abspath(__file__))
chrome = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
os.makedirs(os.path.join(base, "ver"), exist_ok=True)
for nome in sys.argv[1:]:
    w, h = 1440, 900
    s = open(os.path.join(base, "root", "project", nome + ".dc.html")).read()
    m = re.search(r'"width":(\d+),"height":(\d+)', s)
    if m: w, h = int(m.group(1)), int(m.group(2))
    s = s.replace('<script src="./support.js"></script>', '').replace('<x-dc>', '').replace('</x-dc>', '').replace('<helmet>', '').replace('</helmet>', '')
    s = re.sub(r'<script type="text/x-dc".*?</script>', '', s, flags=re.S)
    html = os.path.join(base, "ver", nome + ".html")
    open(html, "w").write(s)
    png = os.path.join(base, "ver", nome + ".png")
    r = subprocess.run([chrome, "--headless=new", "--disable-gpu", "--hide-scrollbars", f"--user-data-dir={base}/ver/perfil", f"--window-size={w},{h}",
                        "--virtual-time-budget=4000", f"--screenshot={png}", "file://" + html], capture_output=True, text=True, timeout=90)
    print(nome, os.path.exists(png) and os.path.getsize(png), r.returncode)
