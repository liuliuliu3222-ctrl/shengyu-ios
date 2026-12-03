#!/usr/bin/env python3
"""从 GitHub Actions artifact 下载构建好的 IPA（仅用于本地取回，交付时用）。"""
import os, sys, json, urllib.request, urllib.error, zipfile, io

TOKEN = os.environ.get("GH_TOKEN", "")
REPO = "liuliuliu3222-ctrl/shengyu-ios"
RUN_ID = sys.argv[1] if len(sys.argv) > 1 else None
if not TOKEN or not RUN_ID:
    print("用法: GH_TOKEN=xxx python3 fetch_ipa.py <run_id>")
    sys.exit(1)

H = {"Authorization": f"token {TOKEN}", "Accept": "application/vnd.github+json"}

def get(url):
    req = urllib.request.Request(url, headers=H)
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.load(r)

arts = get(f"https://api.github.com/repos/{REPO}/actions/runs/{RUN_ID}/artifacts")
artifact = next((a for a in arts.get("artifacts", []) if "IPA" in a["name"]), None)
if not artifact:
    print("未找到 IPA artifact", [a["name"] for a in arts.get("artifacts", [])])
    sys.exit(1)

print("下载 artifact:", artifact["name"], artifact["size"], "bytes")
req = urllib.request.Request(artifact["archive_download_url"], headers=H)
with urllib.request.urlopen(req, timeout=120) as r:
    data = r.read()

z = zipfile.ZipFile(io.BytesIO(data))
ipa_name = next((n for n in z.namelist() if n.endswith(".ipa")), None)
if not ipa_name:
    print("artifact 中无 .ipa", z.namelist()); sys.exit(1)
out = "/workspace/" + os.path.basename(ipa_name)
with open(out, "wb") as f:
    f.write(z.read(ipa_name))
print("已保存:", out, os.path.getsize(out), "bytes")
