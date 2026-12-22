"""Fetch the OCR traineddata during build, not during application use."""
from pathlib import Path
from urllib.request import urlopen
import shutil
BASE="https://raw.githubusercontent.com/tesseract-ocr/tessdata_fast/main/"
dest=Path(__file__).parent/"tessdata"
dest.mkdir(exist_ok=True)
for name in ("chi_sim","chi_tra","eng"):
    path=dest/(name+".traineddata")
    if path.exists() and path.stat().st_size>100000: continue
    tmp=path.with_suffix(".download")
    with urlopen(BASE+path.name,timeout=60) as response, tmp.open("wb") as fout:
        shutil.copyfileobj(response,fout)
    if tmp.stat().st_size<100000: raise RuntimeError("语言包不完整: "+name)
    tmp.replace(path)
