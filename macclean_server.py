#!/usr/bin/env python3
"""
MAccleaN web server — serves the MAccleaN dashboard UI.
Usage: python3 macclean_server.py [path/to/macclean.sh] [--port PORT]
       ./macclean.sh --serve
"""
import http.server
import socketserver
import json
import subprocess
import sys
import os
import threading
import webbrowser

PORT = 7420
SCRIPT_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "macclean.sh")

# ---------------------------------------------------------------------------
# HTML dashboard (dark terminal card design)
# ---------------------------------------------------------------------------
HTML = r"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>MAccleaN</title>
<link rel="icon" type="image/svg+xml" href="/logo.svg">
<style>
*{box-sizing:border-box;margin:0;padding:0}
:root{
  --bg:#0d1117;--bg2:#2C333D;--bg3:#21262d;--border:#30363d;
  --text:#c9d1d9;--dim:#8b949e;--dimmer:#6e7681;
  --green:#3fb950;--green-dk:#238636;--blue:#58a6ff;
  --red:#f85149;--orange:#f0883e;
  --mono:'SF Mono','Fira Code','Cascadia Code',monospace;
}
body{background:var(--bg);color:var(--text);font-family:var(--mono);font-size:13px;min-height:100vh}

/* topbar */
.topbar{background:var(--bg2);border-bottom:1px solid var(--border);
  padding:12px 24px;display:flex;align-items:center;justify-content:space-between;
  position:sticky;top:0;z-index:100;gap:12px;flex-wrap:wrap}
.logo{display:flex;align-items:center;gap:10px}
.logo img{height:28px;width:auto;display:block}
.logo h1{font-size:15px;font-weight:bold;color:#fff}
.badge{background:var(--green-dk);color:#fff;font-size:10px;padding:2px 8px;border-radius:10px}
.disk-info{color:var(--dim);font-size:11px}

/* summary */
.summary{background:#0a0f16;border-bottom:1px solid #1c2a35;
  padding:14px 24px;display:flex;align-items:center;gap:24px;flex-wrap:wrap}
.total-label{color:var(--blue);font-size:10px;text-transform:uppercase;letter-spacing:1px}
.total-value{color:var(--green);font-size:24px;font-weight:bold;font-family:var(--mono)}
.chart-wrap{flex:1;min-width:180px}
.stacked{display:flex;height:8px;border-radius:4px;overflow:hidden;gap:1px}
.legend{display:flex;gap:10px;margin-top:6px;flex-wrap:wrap}
.leg{font-size:10px;color:var(--dim);display:flex;align-items:center;gap:4px}
.leg-dot{width:8px;height:8px;border-radius:2px;flex-shrink:0}
.actions{display:flex;align-items:center;gap:10px;flex-wrap:wrap}
.sel-info{color:var(--dim);font-size:11px;white-space:nowrap}

/* buttons */
.btn{padding:6px 16px;border-radius:6px;font-family:var(--mono);font-size:12px;
  cursor:pointer;border:none;transition:all .15s}
.btn-primary{background:var(--green-dk);color:#fff;font-weight:bold}
.btn-primary:hover:not(:disabled){background:#2ea043}
.btn-primary:disabled{opacity:.4;cursor:not-allowed}
.btn-ghost{background:var(--bg2);color:var(--text);border:1px solid var(--border)}
.btn-ghost:hover{background:var(--bg3)}

/* main */
.main{padding:20px 24px}
.grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(270px,1fr));gap:12px;margin-bottom:16px}

/* card */
.card{background:var(--bg2);border:1px solid var(--border);border-radius:8px;
  padding:14px;cursor:pointer;transition:all .15s;user-select:none}
.card:hover:not(.ro){border-color:#58a6ff33;background:#161b22ee}
.card.sel{border:2px solid var(--green-dk);background:#0d1f0d}
.card.ro{opacity:.55;cursor:default;border-style:dashed}
.card-hdr{display:flex;justify-content:space-between;align-items:flex-start;margin-bottom:10px}
.card-name{color:var(--dim);font-size:9px;text-transform:uppercase;letter-spacing:1px;margin-bottom:4px}
.card-size{color:#fff;font-size:22px;font-weight:bold}
.cbadge{font-size:9px;padding:2px 7px;border-radius:3px;font-weight:bold;white-space:nowrap}
.cb-sel{background:var(--green-dk);color:#fff}
.cb-ro{background:var(--bg3);color:var(--dim)}
.cb-big{background:#da363322;color:var(--red);border:1px solid #da363344}
.bar-wrap{height:4px;background:var(--bg3);border-radius:2px;margin-bottom:8px;overflow:hidden}
.bar-fill{height:100%;border-radius:2px;transition:width .4s}
.card-meta{font-size:10px;color:var(--dim)}
.card-flag{font-size:10px;font-weight:bold;margin-bottom:2px;color:var(--red)}

/* section label */
.sec-label{color:var(--dimmer);font-size:10px;text-transform:uppercase;letter-spacing:1.5px;
  margin-bottom:10px;display:flex;align-items:center;gap:8px}
.sec-label::after{content:'';flex:1;height:1px;background:var(--border)}

/* loading */
.loading{display:flex;align-items:center;justify-content:center;
  min-height:200px;color:var(--dim);flex-direction:column;gap:12px}
.spin{width:24px;height:24px;border:2px solid var(--border);
  border-top-color:var(--blue);border-radius:50%;animation:spin .8s linear infinite}
@keyframes spin{to{transform:rotate(360deg)}}

/* log */
.log-wrap{margin-top:16px}
.log{background:#0a0e14;border:1px solid var(--border);border-radius:8px;
  padding:12px 16px;font-size:11px;color:var(--dim);
  max-height:200px;overflow-y:auto;line-height:1.7}
.lo{color:var(--dim)}.lok{color:var(--green)}.lerr{color:var(--red)}
.lhdr{color:var(--blue);font-weight:bold}.ldone{color:var(--green);font-weight:bold}

/* error */
.err{background:#2a0a0a;border:1px solid #da363344;border-radius:6px;
  padding:12px 16px;color:var(--red);font-size:12px}

/* deep clean section */
.deep-label{color:#d29922}
.deep-note{font-size:11px;color:var(--dimmer);margin-bottom:12px;margin-top:-6px}
.card-warn-aggressive{border-color:#4a3800}
.card-warn-aggressive:hover:not(.ro){border-color:#d2992266}
.card-warn-aggressive.sel{border-color:#d29922;background:#1f1500}
.card-warn-irreversible{border-color:#4a0000}
.card-warn-irreversible:hover:not(.ro){border-color:#da363366}
.card-warn-irreversible.sel{border-color:#da3633;background:#1f0000}
.cb-aggr{background:#4a380044;color:#d29922;border:1px solid #d2992266}
.cb-irrev{background:#4a000044;color:#f85149;border:1px solid #da363366}

/* file list */
.file-list{margin-top:8px;border-top:1px solid var(--border);padding-top:8px;
  max-height:160px;overflow-y:auto}
.file-item{display:flex;align-items:baseline;gap:6px;padding:2px 0;font-size:10px}
.file-name{color:var(--text);font-weight:bold;flex-shrink:0;max-width:160px;
  overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.file-dir{color:var(--dimmer);flex:1;overflow:hidden;text-overflow:ellipsis;
  white-space:nowrap;font-size:9px}
.file-sz{color:var(--dim);flex-shrink:0;text-align:right}
.btn-expand{margin-top:6px;background:transparent;border:1px solid var(--border);
  color:var(--dim);font-family:var(--mono);font-size:10px;padding:2px 8px;
  border-radius:3px;cursor:pointer;width:100%}
.btn-expand:hover{background:var(--bg3);color:var(--text)}

/* cleaning state */
.cleaning .card{pointer-events:none;opacity:.5}

/* footer */
.footer{border-top:1px solid var(--border);padding:20px 24px;margin-top:8px;
  display:flex;align-items:center;justify-content:space-between;flex-wrap:wrap;gap:16px}
.coffee{display:flex;align-items:center;gap:14px}
.coffee-text{font-size:11px;color:var(--dim)}
.coffee-text strong{color:var(--text);display:block;margin-bottom:2px;font-size:12px}
.addr-row{display:flex;align-items:center;gap:6px;margin-top:6px}
.addr{background:var(--bg3);border:1px solid var(--border);border-radius:4px;
  padding:4px 10px;font-size:10px;color:var(--blue);font-family:var(--mono);
  letter-spacing:.3px;cursor:pointer;white-space:nowrap;overflow:hidden;
  text-overflow:ellipsis;max-width:260px;transition:background .15s}
.addr:hover{background:#1c2a3a}
.copy-btn{background:var(--bg3);border:1px solid var(--border);border-radius:4px;
  padding:4px 8px;font-size:10px;color:var(--dim);font-family:var(--mono);
  cursor:pointer;white-space:nowrap;transition:all .15s}
.copy-btn:hover{background:var(--bg2);color:var(--text)}
.copy-ok{color:var(--green) !important;border-color:var(--green) !important}
.network-badge{font-size:9px;padding:1px 6px;border-radius:3px;
  background:#1a1f3a;color:#58a6ff;border:1px solid #58a6ff44;white-space:nowrap}

@media(max-width:600px){
  .topbar,.summary{flex-direction:column;align-items:flex-start}
  .chart-wrap{width:100%}
  .addr{max-width:180px}
}
</style>
</head>
<body>

<div class="topbar">
  <div class="logo">
    <img src="/logo.svg" alt="MAccleaN"><h1>MAccleaN</h1><span class="badge">v2</span>
  </div>
  <span id="disk-info" class="disk-info">scanning…</span>
  <button class="btn btn-ghost" onclick="rescan()">↻ Rescan</button>
</div>

<div class="summary">
  <div>
    <div class="total-label">Total Reclaimable</div>
    <div class="total-value" id="total-val">—</div>
  </div>
  <div class="chart-wrap">
    <div class="stacked" id="stacked"></div>
    <div class="legend" id="legend"></div>
  </div>
  <div class="actions">
    <span class="sel-info" id="sel-info">0 selected</span>
    <button class="btn btn-ghost" id="btn-all" onclick="toggleAll()">Select All</button>
    <button class="btn btn-primary" id="btn-clean" disabled onclick="startClean()">Clean Selected</button>
  </div>
</div>

<div class="main" id="main">
  <div class="loading"><div class="spin"></div><span>Scanning disk…</span></div>
</div>

<script>
const COLORS = ['#e74c3c','#f39c12','#2ecc71','#3498db','#9b59b6',
                '#1abc9c','#e67e22','#e91e63','#00bcd4','#8bc34a'];

let items = [], selected = new Set(), cleaning = false;

const $ = id => document.getElementById(id);

function hsize(kb) {
  if (kb >= 1048576) return (kb/1048576).toFixed(1)+' GB';
  if (kb >= 1024)    return (kb/1024).toFixed(1)+' MB';
  return kb+' KB';
}

function updateSummary() {
  const del = items.filter(x => x.deletable && !x.warning);
  const total = del.reduce((s,x) => s+x.size_kb, 0);
  $('total-val').textContent = total > 0 ? hsize(total) : '0 KB';

  const bar = $('stacked'), leg = $('legend');
  bar.innerHTML = ''; leg.innerHTML = '';
  del.forEach((x, i) => {
    if (!x.size_kb) return;
    const c = COLORS[i % COLORS.length];
    const seg = document.createElement('div');
    seg.style.cssText = `flex:${x.size_kb};background:${c};min-width:3px`;
    seg.title = `${x.label}: ${hsize(x.size_kb)}`;
    bar.appendChild(seg);
    const li = document.createElement('span');
    li.className = 'leg';
    li.innerHTML = `<span class="leg-dot" style="background:${c}"></span>${x.label}`;
    leg.appendChild(li);
  });
}

function updateActions() {
  const n = selected.size;
  const kb = items.filter(x=>selected.has(x.id)).reduce((s,x)=>s+x.size_kb,0);
  $('sel-info').textContent = n === 0 ? '0 selected' : `${n} selected · ${hsize(kb)}`;
  $('btn-clean').disabled = n === 0 || cleaning;
  const hasFilelist = [...selected].some(id => items.find(x=>x.id===id)?.type==='filelist');
  const allCache = [...selected].every(id => items.find(x=>x.id===id)?.type !== 'filelist');
  $('btn-clean').textContent = hasFilelist && allCache ? 'Clean + Trash' : hasFilelist ? '→ Trash' : 'Clean Selected';
  const del = items.filter(x=>x.deletable);
  $('btn-all').textContent = del.length && del.every(x=>selected.has(x.id)) ? 'Deselect All' : 'Select All';
}

function toggleCard(id) {
  if (cleaning) return;
  const item = items.find(x=>x.id===id);
  if (!item || !item.deletable) return;
  selected.has(id) ? selected.delete(id) : selected.add(id);
  renderCards(); updateActions();
}

function toggleAll() {
  const del = items.filter(x=>x.deletable);
  const allSel = del.every(x=>selected.has(x.id));
  del.forEach(x => allSel ? selected.delete(x.id) : selected.add(x.id));
  renderCards(); updateActions();
}

function escHtml(s) {
  return String(s)
    .replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;')
    .replace(/"/g,'&quot;').replace(/'/g,'&#x27;');
}

function toggleFiles(id, btn) {
  const fl = document.getElementById('fl-' + id);
  if (!fl) return;
  const open = fl.style.display !== 'none';
  fl.style.display = open ? 'none' : 'block';
  if (btn) btn.textContent = open ? '▾ View files' : '▴ Hide files';
}

function cardHTML(x, i, maxKb) {
  const c = COLORS[i % COLORS.length];
  const pct = maxKb > 0 ? Math.max((x.size_kb/maxKb)*100, 2) : 2;
  const sel = selected.has(x.id);

  const warnBadge = x.warning === 'irreversible'
    ? `<span class="cbadge cb-irrev">⚠ IRREVERSIBLE</span>`
    : x.warning === 'aggressive'
    ? `<span class="cbadge cb-aggr">⚠ AGGRESSIVE</span>`
    : '';

  const badge = sel
    ? `<span class="cbadge cb-sel">✓</span>`
    : x.biggest
    ? `<span class="cbadge cb-big">▲ BIGGEST</span>`
    : warnBadge;

  const warnBar = x.warning === 'irreversible' ? '#da3633'
               : x.warning === 'aggressive'    ? '#d29922'
               : c;

  const warnClass = x.warning ? ` card-warn-${x.warning}` : '';

  // File-list: expandable file listing
  const fileSection = x.type === 'filelist' && x.files && x.files.length
    ? `<div id="fl-${x.id}" class="file-list" style="display:none">
        ${x.files.map(f => {
          const name = f.path.replace(/.*\//, '');
          const dir = f.path.replace(/\/[^/]*$/, '').replace(/^\/Users\/[^/]+/, '~');
          return `<div class="file-item">
            <span class="file-name" title="${escHtml(f.path)}">${escHtml(name)}</span>
            <span class="file-dir">${escHtml(dir)}</span>
            <span class="file-sz">${escHtml(f.size_human)}</span>
          </div>`;
        }).join('')}
      </div>
      <button class="btn-expand" onclick="event.stopPropagation();toggleFiles('${x.id}',this)">▾ View files</button>`
    : '';

  return `
  <div class="card${sel?' sel':''}${warnClass}" onclick="toggleCard('${x.id}')">
    <div class="card-hdr">
      <div><div class="card-name">${x.label}</div><div class="card-size">${x.size_human}</div></div>
      ${badge}
    </div>
    <div class="bar-wrap"><div class="bar-fill" style="width:${pct}%;background:${warnBar}"></div></div>
    <div class="card-meta">
      ${x.biggest && !sel ? '<div class="card-flag">▲ Biggest offender</div>' : ''}
      ${x.description}
    </div>
    ${fileSection}
  </div>`;
}

function renderCards() {
  const normal = items.filter(x => x.deletable && !x.warning);
  const deep   = items.filter(x => x.deletable && x.warning);
  const ro     = items.filter(x => !x.deletable);
  const maxKb  = Math.max(...items.filter(x=>x.deletable).map(x=>x.size_kb), 1);
  let html = '';

  if (normal.length) {
    html += '<div class="sec-label">Reclaimable</div><div class="grid">';
    normal.forEach((x,i) => html += cardHTML(x, i, maxKb));
    html += '</div>';
  }

  if (deep.length) {
    html += '<div class="sec-label deep-label" style="margin-top:24px">Deep Clean</div>'
          + '<div class="deep-note">These categories require extra care — read the warning on each card before selecting.</div>'
          + '<div class="grid">';
    deep.forEach((x,i) => html += cardHTML(x, normal.length + i, maxKb));
    html += '</div>';
  }

  if (ro.length) {
    html += '<div class="sec-label" style="margin-top:24px">Read-only (manage manually)</div><div class="grid">';
    ro.forEach(x => {
      html += `
      <div class="card ro">
        <div class="card-hdr">
          <div><div class="card-name">${x.label}</div><div class="card-size">${x.size_human}</div></div>
          <span class="cbadge cb-ro">⚠ READ-ONLY</span>
        </div>
        <div class="bar-wrap"><div class="bar-fill" style="width:20%;background:#8b949e"></div></div>
        <div class="card-meta">${x.description}</div>
      </div>`;
    });
    html += '</div>';
  }

  html += '<div id="log-wrap" class="log-wrap" style="display:none">'
        + '<div class="sec-label">Log Output</div>'
        + '<div class="log" id="log"></div></div>';

  $('main').innerHTML = html;
  if (cleaning) $('main').classList.add('cleaning');
}

function appendLog(text, cls) {
  const log = $('log');
  if (!log) return;
  const div = document.createElement('div');
  div.className = cls || 'lo';
  div.textContent = text.replace(/\x1b\[[0-9;]*m/g, '');
  log.appendChild(div);
  log.scrollTop = log.scrollHeight;
}

async function rescan() {
  selected.clear(); items = []; cleaning = false;
  $('main').innerHTML = '<div class="loading"><div class="spin"></div><span>Scanning disk…</span></div>';
  $('total-val').textContent = '—';
  $('stacked').innerHTML = ''; $('legend').innerHTML = '';
  $('disk-info').textContent = 'scanning…';
  updateActions();
  await loadData();
}

async function loadData() {
  try {
    const res = await fetch('/scan');
    const body = await res.json();
    if (!res.ok) throw new Error(body.error || 'HTTP ' + res.status);
    items = body;
    $('disk-info').textContent = `${items.filter(x=>x.deletable).length} categories found`;
    updateSummary(); renderCards(); updateActions();
  } catch(e) {
    $('main').innerHTML = `<div class="err">⚠ Scan error: ${e.message}<br>Check terminal for details.</div>`;
  }
}

async function startClean() {
  if (!selected.size || cleaning) return;
  cleaning = true;
  $('btn-clean').disabled = true;
  $('btn-clean').textContent = '⏳ Cleaning…';
  renderCards();
  $('main').classList.add('cleaning');

  const logWrap = $('log-wrap');
  if (logWrap) logWrap.style.display = 'block';
  appendLog('▶ Starting cleanup…', 'lhdr');

  try {
    const res = await fetch('/clean', {
      method: 'POST',
      headers: {'Content-Type':'application/json'},
      body: JSON.stringify({categories:[...selected]})
    });

    const reader = res.body.getReader();
    const dec = new TextDecoder();
    let buf = '';

    while (true) {
      const {done, value} = await reader.read();
      if (done) break;
      buf += dec.decode(value, {stream:true});
      const lines = buf.split('\n');
      buf = lines.pop();
      for (const line of lines) {
        if (!line.startsWith('data: ')) continue;
        const raw = JSON.parse(line.slice(6));
        if (raw === '__DONE__') {
          appendLog('✓ Done. Rescanning…', 'ldone');
          cleaning = false;
          $('btn-clean').textContent = 'Clean Selected';
          setTimeout(rescan, 1200);
          return;
        }
        let cls = 'lo';
        if (/✓|cleared|ran /.test(raw)) cls = 'lok';
        else if (/[Ee]rror|refusing/.test(raw)) cls = 'lerr';
        else if (/^▸/.test(raw)) cls = 'lhdr';
        appendLog(raw, cls);
      }
    }
  } catch(e) {
    appendLog('Error: ' + e.message, 'lerr');
    cleaning = false;
    $('btn-clean').disabled = false;
    $('btn-clean').textContent = 'Clean Selected';
    $('main').classList.remove('cleaning');
  }
}

loadData();

function copyAddr() {
  const addr = '0x34aB30c0433B57Dfa7c7E687d6e276FE7C77AeD0';
  navigator.clipboard.writeText(addr).then(() => {
    const btn = $('copy-btn');
    btn.textContent = '✓ Copied';
    btn.classList.add('copy-ok');
    setTimeout(() => { btn.textContent = 'Copy'; btn.classList.remove('copy-ok'); }, 2000);
  });
}
</script>

<div class="footer">
  <div class="coffee">
    <span style="font-size:28px">☕</span>
    <div>
      <div class="coffee-text">
        <strong>Buy me a coffee</strong>
        If MAccleaN saved you some disk space, consider sending a token.
      </div>
      <div class="addr-row">
        <span class="network-badge">ERC-20</span>
        <span class="addr" title="0x34aB30c0433B57Dfa7c7E687d6e276FE7C77AeD0"
              onclick="copyAddr()">0x34aB30c0433B57Dfa7c7E687d6e276FE7C77AeD0</span>
        <button id="copy-btn" class="copy-btn" onclick="copyAddr()">Copy</button>
      </div>
    </div>
  </div>
  <div style="font-size:10px;color:var(--dimmer)">Any EVM-compatible token · ETH / USDC / USDT</div>
</div>

</body>
</html>"""


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):
        print(f"  {self.command} {self.path}", file=sys.stderr)

    def log_error(self, fmt, *args):
        print(f"  ERROR: {fmt % args}", file=sys.stderr)

    def is_trusted_request(self):
        """Accept only requests the local dashboard page itself makes.

        A Host check blocks DNS-rebinding pages; an Origin check blocks other
        sites from posting to /clean. Browsers always send Origin on POST.
        """
        allowed = {f"localhost:{PORT}", f"127.0.0.1:{PORT}"}
        if self.headers.get("Host", "") not in allowed:
            return False
        origin = self.headers.get("Origin")
        return origin is None or origin in {f"http://{h}" for h in allowed}

    def reject(self):
        print(f"  rejected {self.command} {self.path} from "
              f"Host={self.headers.get('Host')} Origin={self.headers.get('Origin')}",
              file=sys.stderr)
        self.send_response(403)
        self.send_header("Content-Length", "0")
        self.send_header("Connection", "close")
        self.end_headers()

    def do_GET(self):
        if not self.is_trusted_request():
            self.reject()
            return
        if self.path in ("/", "/index.html"):
            body = HTML.encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Connection", "close")
            self.end_headers()
            self.wfile.write(body)

        elif self.path == "/logo.svg":
            svg_path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "logo.svg")
            try:
                with open(svg_path, "rb") as f:
                    body = f.read()
                self.send_response(200)
                self.send_header("Content-Type", "image/svg+xml")
                self.send_header("Content-Length", str(len(body)))
                self.send_header("Cache-Control", "public, max-age=3600")
                self.send_header("Connection", "close")
                self.end_headers()
                self.wfile.write(body)
            except FileNotFoundError:
                self.send_response(404)
                self.send_header("Content-Length", "0")
                self.send_header("Connection", "close")
                self.end_headers()

        elif self.path == "/scan":
            try:
                print("  scanning…", file=sys.stderr)
                result = subprocess.run(
                    ["bash", SCRIPT_PATH, "--json"],
                    capture_output=True, text=True, timeout=300
                )
                if result.returncode != 0:
                    raise RuntimeError(result.stderr.strip() or "scan failed")
                data = json.loads(result.stdout)
                deletable = sorted(
                    [x for x in data if x["deletable"]],
                    key=lambda x: x["size_kb"], reverse=True
                )
                readonly = [x for x in data if not x["deletable"]]
                if deletable:
                    deletable[0]["biggest"] = True
                body = json.dumps(deletable + readonly).encode()
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.send_header("Connection", "close")
                self.end_headers()
                self.wfile.write(body)
                print(f"  scan ok ({len(data)} items)", file=sys.stderr)
            except Exception as e:
                print(f"  scan error: {e}", file=sys.stderr)
                body = json.dumps({"error": str(e)}).encode()
                self.send_response(500)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.send_header("Connection", "close")
                self.end_headers()
                self.wfile.write(body)

        else:
            self.send_response(404)
            self.send_header("Content-Length", "0")
            self.send_header("Connection", "close")
            self.end_headers()

    def do_POST(self):
        content_type = self.headers.get("Content-Type", "")
        if not self.is_trusted_request() or not content_type.startswith("application/json"):
            self.reject()
            return
        if self.path != "/clean":
            self.send_response(404)
            self.end_headers()
            return

        length = int(self.headers.get("Content-Length", 0))
        body = self.rfile.read(length)
        try:
            payload = json.loads(body)
            categories = payload.get("categories", [])
        except Exception:
            self.send_response(400)
            self.end_headers()
            return

        if not categories:
            self.send_response(400)
            self.end_headers()
            self.wfile.write(b"No categories specified")
            return

        only = ",".join(categories)
        cmd = ["bash", SCRIPT_PATH, "--apply", "--yes", "--only", only]

        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-cache")
        self.send_header("Connection", "close")
        self.end_headers()

        try:
            proc = subprocess.Popen(
                cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                text=True, bufsize=1
            )
            for line in proc.stdout:
                data = json.dumps(line.rstrip("\n"))
                self.wfile.write(f"data: {data}\n\n".encode())
                self.wfile.flush()
            proc.wait()
            self.wfile.write(b'data: "__DONE__"\n\n')
            self.wfile.flush()
        except Exception as e:
            msg = json.dumps(f"Error: {e}")
            self.wfile.write(f"data: {msg}\n\n".encode())
            self.wfile.flush()


def main():
    global PORT, SCRIPT_PATH

    args = sys.argv[1:]
    i = 0
    while i < len(args):
        if args[i] == "--port" and i + 1 < len(args):
            PORT = int(args[i + 1]); i += 2
        elif not args[i].startswith("--"):
            SCRIPT_PATH = os.path.abspath(args[i]); i += 1
        else:
            i += 1

    if not os.path.isfile(SCRIPT_PATH):
        print(f"ERROR: macclean.sh not found at {SCRIPT_PATH}", file=sys.stderr)
        sys.exit(1)

    url = f"http://localhost:{PORT}"
    print(f"MAccleaN  →  {url}")
    print("Press Ctrl+C to stop.")

    def notify(msg):
        subprocess.run(
            ["osascript", "-e",
             f'display notification "{msg}" with title "MAccleaN"'],
            capture_output=True
        )

    def open_browser():
        import time; time.sleep(0.4)
        notify(f"Dashboard open at {url}")
        subprocess.run(["open", url], capture_output=True)

    threading.Thread(target=open_browser, daemon=True).start()

    class ThreadedServer(socketserver.ThreadingMixIn, socketserver.TCPServer):
        allow_reuse_address = True
        daemon_threads = True

    with ThreadedServer(("127.0.0.1", PORT), Handler) as httpd:
        try:
            httpd.serve_forever()
        except KeyboardInterrupt:
            print("\nStopped.")


if __name__ == "__main__":
    main()
