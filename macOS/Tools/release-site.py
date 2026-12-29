"""Render the public bilingual download page beside two verified release feeds."""

import argparse
import base64
from pathlib import Path
import re

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("stage", type=Path, help="Root containing stable/ and deepseek/stable/")
parser.add_argument("--version", required=True)
parser.add_argument("--build", required=True, type=int)
args = parser.parse_args()
p, version, build = args.stage, args.version, args.build
if not re.fullmatch(r"[0-9]{1,8}(?:\.[0-9]{1,8}){1,2}", version) or build < 1:
    parser.error("Invalid version or build")

logo = Path(__file__).resolve().parents[1] / "Resources/Styles/Flow/Oddot-256.png"
icon = base64.b64encode(logo.read_bytes()).decode("ascii")

for en in (False, True):
    def t(c, e):
        return e if en else c
    cards = []
    for provider,folder,name,info in [('Codex','stable',f'Oddot-{build}.zip',t('使用 Codex 登录和工作。','Sign in and work with Codex.')),('DeepSeek','deepseek/stable',f'Oddot-DeepSeek-{build}.zip',t('在「模型与 API」中配置模型服务。','Configure your provider in Models & API.'))]:
        path=folder+'/'+name
        size=(p/path).stat().st_size/1000000
        cards.append(f'''<article><h2><span>Oddot</span> {provider}</h2><p>{info}</p>
<a class="btn" download href="{path}">{t('下载','Download')} {provider} <b>↓</b></a>
<footer>ZIP · {size:.1f} MB <a href="{path}.sha256">SHA-256</a></footer></article>''')
    (p / t('index.html', 'en.html')).write_text(f'''<!doctype html><html lang="{t('zh-Hans','en')}"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Oddot · {t("下载","Download")}</title>
<style>
:root{{color-scheme:dark;font:16px/1.65 system-ui,sans-serif;color:#f2f5ff;background:#0c101c}}*{{box-sizing:border-box}}body{{margin:0;min-height:100vh;background:radial-gradient(ellipse at 22% 5%,#242355,transparent 58%),radial-gradient(ellipse at 89% 72%,#0e293d,transparent 54%)}}
main{{width:min(880px,90vw);margin:auto;padding:35px 0 70px}}nav,footer{{display:flex;align-items:center;justify-content:space-between;gap:12px}}nav strong{{display:flex;align-items:center;gap:10px;font-size:20px;letter-spacing:-.6px}}a{{color:#aadffc;text-decoration:none}}a:hover{{text-decoration:underline}}a:focus-visible{{outline:3px solid white;outline-offset:5px}}h1{{font-size:clamp(38px,6vw,64px);line-height:1.2;letter-spacing:-.04em;margin:60px 0 16px}}h2{{margin:0;font-size:26px;letter-spacing:-.5px}}p,footer,span{{color:#bdc5df}}section{{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,305px),1fr));gap:20px;margin:38px 0}}
article{{display:flex;flex-direction:column;gap:14px;background:#ffffff08;border:1px solid #ffffff23;border-radius:24px;padding:30px}}article p{{margin:0 0 13px;flex:1}}.btn{{display:flex;justify-content:space-between;align-items:center;background:linear-gradient(105deg,#d7d3ff,#abe6ff);border-radius:12px;padding:13px 18px;font-weight:650;color:#141f38}}article+article .btn{{background:linear-gradient(105deg,#c4dcff,#98f1e1)}}footer{{font-size:14px}}aside{{max-width:760px;font-size:15px}}aside p{{margin:.6em 0}}nav a{{font-size:15px}}nav div{{display:flex;gap:1em}}
</style><main><nav><strong><img alt="" width="42" height="42" src="data:image/png;base64,{icon}">Oddot</strong><div><a href="/oddot-connectors/">{t('连接器','Connectors')}</a><a href="{t('en.html','./')}">{t('English','中文')}</a></div></nav>
<h1>{t('下载 Oddot','Download Oddot')}</h1><p>{version} · {t('构建','Build')} {build}　/　Apple Silicon · macOS 26+</p>
<section>{''.join(cards)}</section>
<aside><strong>{t('安装与升级','Installation and updates')}</strong>
<p>{t('两个版本使用独立的资料库和更新通道。请分别解压。首次并存安装时，将 DeepSeek 版改名为 Oddot DeepSeek.app，再把两份应用放入「应用程序」文件夹。','The two apps use separate libraries and update channels. Extract the ZIPs separately. To install both for the first time, rename the DeepSeek app to Oddot DeepSeek.app before moving both apps to Applications.')}</p>
<p>{t('旧测试版用户请先退出应用，手动替换同一版本一次，保留原文件名和资料目录。以后可在应用内更新。','Coming from an earlier test build? Quit the app and replace the matching edition manually once, keeping its file name and data directory. Future updates are available in the app.')}</p>
<p>{t('应用使用本地签名，未经 Apple 公证。请核对下载来源和 SHA-256。系统可能要求重新授权。','These apps are signed locally and have not been notarized by Apple. Verify the download source and SHA-256. macOS may ask you to grant permissions again.')}</p></aside></main></html>''', encoding='utf-8')
