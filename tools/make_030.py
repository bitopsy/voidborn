#!/usr/bin/env python3
"""Rebuild voidborn 0.30 from the original 0.29 archive:
     python3 make_030.py <voidborn-0.29.sdz> <out-dir>
writes <out-dir>/voidborn.sdz  and  <out-dir>/voidborn_0.30_changes.patch"""
import os, sys, shutil, zipfile, subprocess, hashlib
here = os.path.dirname(os.path.abspath(__file__))
src, out = sys.argv[1], sys.argv[2]
work = "/tmp/vb_work"
shutil.rmtree(work, ignore_errors=True)
for d in ("old", "vb"):
    zipfile.ZipFile(src).extractall(os.path.join(work, d))
import importlib.util
spec = importlib.util.spec_from_file_location("build_030", os.path.join(here, "build_030.py"))
b = importlib.util.module_from_spec(spec); sys.path.insert(0, here); spec.loader.exec_module(b)
b.ROOT = os.path.join(work, "vb")
b.main()
os.makedirs(out, exist_ok=True)
new = os.path.join(out, "voidborn.sdz")
if os.path.exists(new): os.remove(new)
orig = zipfile.ZipFile(src)
order = [i.filename for i in orig.infolist() if not i.filename.endswith("/")]
files = []
for dp, dn, fn in os.walk(b.ROOT):
    for f in fn: files.append(os.path.relpath(os.path.join(dp, f), b.ROOT).replace(os.sep, "/"))
order = [n for n in order if n in set(files)] + sorted(set(files) - set(order))
with zipfile.ZipFile(new, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
    for n in order: z.write(os.path.join(b.ROOT, n), n)
# text patch (binary files are listed, not diffed)
p = subprocess.run(["diff", "-ruN", "--exclude=*.png", "--exclude=*.s3o", "old", "vb"], cwd=work, capture_output=True, text=True)
open(os.path.join(out, "voidborn_0.30_changes.patch"), "w").write(p.stdout.replace("old/", "a/").replace("vb/", "b/"))
print("wrote", new, "and the patch")
