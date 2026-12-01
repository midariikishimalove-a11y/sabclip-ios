#!/usr/bin/env python3
import json, argparse, hashlib, html, mimetypes, os, re, shutil, subprocess, threading, time
from pathlib import Path
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit, parse_qs, urlencode
from email.utils import formatdate
from datetime import datetime

p=argparse.ArgumentParser(); p.add_argument('--clips',required=True); p.add_argument('--port',type=int,default=18766); p.add_argument('--cache',required=True); args=p.parse_args()
ROOT=Path(args.clips).expanduser().resolve(); CACHE=Path(args.cache).expanduser(); CACHE.mkdir(parents=True,exist_ok=True)
EXT={'.mp4','.m4v','.mov','.webm','.mkv','.avi'}; FFMPEG=shutil.which('ffmpeg'); lock=threading.BoundedSemaphore(1)
CSS='''*{box-sizing:border-box}html{color-scheme:dark}body{margin:0;background:#17121f;color:#f4ecff;font:16px -apple-system,BlinkMacSystemFont,system-ui,sans-serif;min-height:100dvh}header{position:sticky;top:0;z-index:5;background:#21182eef;border-bottom:1px solid #49365d;padding:calc(12px + env(safe-area-inset-top)) 16px 12px;backdrop-filter:blur(14px)}.head{max-width:1000px;margin:auto;display:flex;align-items:center;gap:12px}.mark{width:45px;height:45px;border-radius:15px;display:grid;place-items:center;background:#47305e;color:#d3afff;font-size:24px}.brand{font-size:21px;font-weight:800;letter-spacing:-.6px}.sub{color:#bdabcf;font-size:12px}.refresh{margin-left:auto}.wrap{max-width:1000px;margin:auto;padding:18px 14px calc(28px + env(safe-area-inset-bottom))}h1{font-size:24px;margin:0 0 5px}p{line-height:1.45}.muted{color:#b9a8c9;font-size:13px}.search{display:flex;gap:8px;margin:18px 0}input{font:inherit;width:100%;min-width:0;background:#261d32;border:1px solid #523c67;border-radius:13px;color:#fff;padding:12px}button,.btn{font:inherit;font-weight:650;display:inline-flex;align-items:center;justify-content:center;gap:7px;min-height:46px;padding:10px 13px;background:#38294c;color:#f7efff;border:1px solid #54406b;border-radius:12px;text-decoration:none;cursor:pointer}.primary{background:#c39aef;color:#21132f;border-color:#c39aef}.grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:16px}.card{min-width:0;overflow:hidden;border:1px solid #4a365d;background:#2a2137;border-radius:20px}.preview{display:block;position:relative;aspect-ratio:16/9;background:linear-gradient(135deg,#3d2a54,#20182d);overflow:hidden}.preview img{display:block;width:100%;height:100%;object-fit:cover}.play{position:absolute;top:50%;left:50%;transform:translate(-50%,-50%);border-radius:50%;width:52px;height:52px;background:#17121fba;color:white;display:grid;place-items:center;font-size:22px;border:1px solid #ffffff55}.info{padding:14px}.name{font-size:17px;font-weight:750;overflow-wrap:anywhere;margin-bottom:6px}.actions{display:grid;grid-template-columns:1fr 1fr;gap:8px;margin-top:13px}.pager{display:flex;justify-content:space-between;align-items:center;margin:20px 0}.player{width:100%;max-height:70vh;background:#000;border-radius:14px}.notice{padding:16px;background:#2a2137;border:1px solid #4a365d;border-radius:15px}.back{display:inline-block;margin:0 0 14px;color:#d5b1ff;text-decoration:none}.foot{text-align:center;margin-top:22px;color:#a796ba;font-size:12px}@media(max-width:700px) and (orientation:portrait){.grid{grid-template-columns:1fr}}@media(max-width:480px){.grid{grid-template-columns:1fr}.wrap{padding:16px 12px}.brand{font-size:20px}}@media(orientation:landscape) and (max-height:500px){header{position:relative}.grid{grid-template-columns:repeat(2,minmax(0,1fr))}}'''
def esc(x): return html.escape(str(x),quote=True)
def scan():
    out={}
    if ROOT.is_dir():
        for folder, dirs, files in os.walk(ROOT,followlinks=False):
            dirs[:]=[d for d in dirs if not d.startswith('.') and not (Path(folder)/d).is_symlink()]
            for name in files:
                f=Path(folder)/name
                if name.startswith('.') or f.suffix.lower() not in EXT or f.is_symlink(): continue
                try:
                    st=f.stat(); rel=f.relative_to(ROOT).as_posix()
                    if not f.is_file() or st.st_size==0: continue
                    key=hashlib.sha256(rel.encode()).hexdigest()[:32]; out[key]=(f,st)
                except (OSError,ValueError): continue
    return out

def page(title,body):
    return ('<!doctype html><html lang="pt-BR"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover"><meta name="theme-color" content="#21182e"><meta name="apple-mobile-web-app-title" content="SabClip"><title>'+esc(title)+' · SabClip</title><style>'+CSS+'</style></head><body><header><div class="head"><div class="mark" aria-hidden="true">◈</div><div><div class="brand">SabClip Mobile</div><div class="sub">Biblioteca privada</div></div><a class="btn refresh" href="/">Atualizar</a></div></header><main class="wrap">'+body+'<div class="foot">SabClip • Seus clipes, onde estiver</div></main></body></html>').encode()
def size(n): return f'{n/1048576:.1f} MB'.replace('.',',')
def card(k,f,st):
    return f'<article class="card"><a class="preview" href="/watch/{k}" aria-label="Assistir {esc(f.stem)}"><img loading="lazy" src="/thumb/{k}" alt="" width="480" height="270"><span class="play">▶</span></a><div class="info"><div class="name">{esc(f.stem)}</div><div class="muted">{esc(datetime.fromtimestamp(st.st_mtime).strftime("%d/%m/%Y · %H:%M"))} · {size(st.st_size)}</div><div class="actions"><a class="btn" href="/watch/{k}">▶ Assistir</a><a class="btn primary" href="/download/{k}" download>↓ Baixar</a></div></div></article>'
PLACEHOLDER=b'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 480 270"><rect width="480" height="270" fill="#38294c"/><path d="M210 100l70 35-70 35z" fill="#a988cb"/></svg>'
class Handler(BaseHTTPRequestHandler):
    protocol_version='HTTP/1.1'
    def log_message(self,*a): pass
    def do_HEAD(self): self.handle_get(True)
    def do_GET(self): self.handle_get(False)
    def common(self):
        self.send_header('X-Content-Type-Options','nosniff'); self.send_header('Referrer-Policy','no-referrer'); self.send_header('Content-Security-Policy',"default-src 'none'; style-src 'unsafe-inline'; img-src 'self'; media-src 'self'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'")
    def send_bytes(self,data,ctype,head=False,status=200,cache='no-store'):
        self.send_response(status); self.common(); self.send_header('Content-Type',ctype); self.send_header('Cache-Control',cache); self.send_header('Content-Length',str(len(data))); self.end_headers()
        if not head: self.wfile.write(data)
    def handle_get(self,head):
        try: self.route(head)
        except (BrokenPipeError,ConnectionResetError): pass
    def route(self,head):
        u=urlsplit(self.path); path=u.path
        if path=='/health': return self.send_bytes(b'OK','text/plain',head)
        if path=='/api/v1/clips':
            items=sorted(scan().items(),key=lambda x:x[1][1].st_mtime,reverse=True)
            data=[{'id':k,'name':f.stem,'filename':f.name,'bytes':st.st_size,'modified':st.st_mtime} for k,(f,st) in items]
            return self.send_bytes(json.dumps({'clips':data},ensure_ascii=False).encode('utf-8'),'application/json; charset=utf-8',head)
        if path=='/':
            q=parse_qs(u.query); term=q.get('q',[''])[0][:200]; items=sorted(scan().items(),key=lambda x:x[1][1].st_mtime,reverse=True); total=len(items)
            items=[(k,v) for k,v in items if term.casefold() in v[0].stem.casefold()]; pages=max(1,(len(items)+23)//24)
            try: num=min(pages,max(1,int(q.get('page',['1'])[0])))
            except ValueError: num=1
            def nav(n,label): return f'<a class="btn" href="/?{esc(urlencode({"q":term,"page":n}))}">{label}</a>'
            content=f'<h1>Meus clipes</h1><div class="muted">{total} vídeos na biblioteca · mais recentes primeiro</div><form class="search" action="/" method="get"><input type="search" name="q" placeholder="Buscar clipes…" value="{esc(term)}" aria-label="Buscar clipes"><button>Buscar</button></form>'
            if not ROOT.is_dir(): content+='<div class="notice">Pasta de clipes não encontrada. Confira a configuração no computador.</div>'
            elif not items: content+='<div class="notice">Nenhum clipe encontrado.</div>'
            else: content+='<div class="grid">'+''.join(card(k,*v) for k,v in items[(num-1)*24:num*24])+'</div>'
            if pages>1: content+='<div class="pager">'+(nav(num-1,'← Anterior') if num>1 else '<span></span>')+f'<span class="muted">{num} / {pages}</span>'+(nav(num+1,'Próxima →') if num<pages else '<span></span>')+'</div>'
            return self.send_bytes(page('Biblioteca',content),'text/html; charset=utf-8',head)
        m=re.fullmatch(r'/(watch|media|download|thumb)/([0-9a-f]{32})',path)
        if not m: return self.send_bytes(b'Not found','text/plain',head,404)
        kind,key=m.groups(); item=scan().get(key)
        if not item: return self.send_bytes(b'Clipe nao encontrado','text/plain',head,404)
        f,st=item
        if kind=='watch':
            content=f'<a class="back" href="/">← Todos os clipes</a><h1>{esc(f.stem)}</h1><p class="muted">{size(st.st_size)} · {esc(f.suffix.upper()[1:])}</p><video class="player" controls playsinline preload="metadata" poster="/thumb/{key}" src="/media/{key}"></video><div class="actions"><a class="btn primary" href="/download/{key}" download>↓ Baixar vídeo</a><a class="btn" href="/media/{key}">Abrir vídeo</a></div><p class="muted">No iPhone: após baixar, abra o vídeo em Arquivos, toque em Compartilhar e em Salvar Vídeo (se o formato for compatível). Se não reproduzir no Safari, baixe o original.</p>'
            return self.send_bytes(page(f.stem,content),'text/html; charset=utf-8',head)
        if kind=='thumb':
            dest=CACHE/f'{key}-{st.st_mtime_ns}-{st.st_size}.jpg'
            if FFMPEG and not dest.exists() and not head:
                with lock:
                    if not dest.exists():
                        temp=dest.with_suffix('.tmp.jpg')
                        try:
                            subprocess.run([FFMPEG,'-nostdin','-loglevel','error','-threads','1','-ss','0.2','-i',str(f),'-frames:v','1','-vf','scale=480:-2','-threads','1','-y',str(temp)],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=12,check=True); temp.replace(dest)
                        except (OSError,subprocess.SubprocessError): temp.unlink(missing_ok=True)
            if dest.exists(): return self.send_bytes(dest.read_bytes(),'image/jpeg',head,cache='private, max-age=3600')
            return self.send_bytes(PLACEHOLDER,'image/svg+xml',head,cache='private, max-age=20')
        self.serve_file(f,kind=='download',head)
    def serve_file(self,f,download,head):
        from urllib.parse import quote
        try:
            stream=f.open('rb'); st=os.fstat(stream.fileno()); n=st.st_size
        except OSError: return self.send_bytes(b'Not found','text/plain',head,404)
        with stream:
            start,end=0,n-1; ranged=False; raw=self.headers.get('Range')
            if raw:
                m=re.fullmatch(r'bytes=(\d*)-(\d*)',raw.strip()); valid=bool(m and (m[1] or m[2]) and n)
                if valid:
                    if not m[1]: start=max(0,n-int(m[2])); end=n-1
                    else: start=int(m[1]); end=min(n-1,int(m[2])) if m[2] else n-1
                    valid=start<=end and start<n
                if not valid:
                    self.send_response(416); self.common(); self.send_header('Content-Range',f'bytes */{n}'); self.send_header('Content-Length','0'); self.end_headers(); return
                ranged=True
            length=max(0,end-start+1); self.send_response(206 if ranged else 200); self.common(); self.send_header('Content-Type',mimetypes.guess_type(f.name)[0] or 'application/octet-stream'); self.send_header('Accept-Ranges','bytes'); self.send_header('Content-Length',str(length)); self.send_header('Cache-Control','private, no-cache'); self.send_header('Last-Modified',formatdate(st.st_mtime,usegmt=True))
            if ranged: self.send_header('Content-Range',f'bytes {start}-{end}/{n}')
            if download: self.send_header('Content-Disposition',"attachment; filename=\"clip"+f.suffix.lower()+"\"; filename*=UTF-8''"+quote(f.name,safe=''))
            self.end_headers()
            if not head:
                stream.seek(start); remaining=length
                while remaining:
                    data=stream.read(min(256*1024,remaining))
                    if not data: break
                    self.wfile.write(data); remaining-=len(data)

if __name__=='__main__':
    server=ThreadingHTTPServer(('127.0.0.1',args.port),Handler); server.daemon_threads=True; print(f'SabClip Mobile: http://127.0.0.1:{args.port} — {ROOT}',flush=True); server.serve_forever()
