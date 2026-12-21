import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pagina
for nome in sys.argv[1:]:
    print(nome, getattr(pagina, nome)())
