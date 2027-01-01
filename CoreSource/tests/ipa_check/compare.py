#!/usr/bin/env python3
# What changed between two builds' IPAs, before a build goes to the signer: files added, gone and changed, Info.plist values,
# the App Group in the app and the widget, and whether the app contains the new texts.
# usage: python3 -I CoreSource/tests/ipa_check/compare.py old.ipa new.ipa ["a text the new app must contain" ...]
# Fails on: a file gone or added, another System.core content, another App Group or none, a missing text, an older or same build number.
import io,plistlib,re,struct,sys,zipfile

def entitlements(b):
    """The App Groups in a Mach-O file's signature (or in the plain file, if it isn't signed)."""
    if b[:4]==b'\xca\xfe\xba\xbe': b=b[struct.unpack('>I',b[16:20])[0]:]
    if b[:4]!=b'\xcf\xfa\xed\xfe': return None
    at=32
    for _ in range(struct.unpack('<I',b[16:20])[0]):
        cmd,size=struct.unpack('<II',b[at:at+8])
        if cmd==0x1d:
            off=struct.unpack('<I',b[at+8:at+12])[0]; n=struct.unpack('>I',b[off+8:off+12])[0]
            for i in range(n):
                o=off+struct.unpack('>I',b[off+16+8*i:off+20+8*i])[0]; magic,length=struct.unpack('>II',b[o:o+8])
                if magic==0xfade7171: return plistlib.loads(b[o+8:o+length]).get('com.apple.security.application-groups')
        at+=size
    return None

def plain(x): return {k:str(v) for k,v in x.items()}
old,new=(zipfile.ZipFile(p) for p in sys.argv[1:3]); texts=sys.argv[3:]; bad=[]
a,b=({i.filename:i for i in z.infolist() if not i.is_dir()} for z in (old,new))
print(f'files: {len(a)} -> {len(b)}; IPA bytes {sum(i.compress_size for i in a.values())} -> {sum(i.compress_size for i in b.values())}')
for what,names in (('GONE',sorted(a.keys()-b.keys())),('ADDED',sorted(b.keys()-a.keys()))):
    for n in names: bad.append(f'{what}: {n}')
root=next(n for n in b if re.fullmatch(r'Payload/[^/]+\.app/Info\.plist',n))[:-10]
same=0
for n in sorted(a.keys()&b.keys()):
    if a[n].CRC==b[n].CRC and a[n].file_size==b[n].file_size: same+=1; continue
    note=''
    if n.endswith('.plist') and not n.endswith('CodeResources'):
        try:
            x,y=plain(plistlib.loads(old.read(n))),plain(plistlib.loads(new.read(n)))
            note='  '+'; '.join(f'{k}: {x.get(k,"-")[:60]} -> {y.get(k,"-")[:60]}' for k in sorted(x.keys()|y.keys()) if x.get(k)!=y.get(k))
        except Exception: pass
    elif n.endswith('System.core'):
        x,y=({i.filename:i.CRC for i in zipfile.ZipFile(io.BytesIO(z.read(n))).infolist()} for z in (old,new))
        d=sorted(k for k in x.keys()|y.keys() if x.get(k)!=y.get(k)); note='  same content' if not d else '  OTHER CONTENT: '+', '.join(d[:20])
        if d: bad.append('System.core has other content')
    print(f'changed: {n[len(root):] if n.startswith(root) else n}  {a[n].file_size} -> {b[n].file_size}{note}')
print(f'the same: {same}')
infos=[n for n in b if re.search(r'\.(app|appex)/Info\.plist$',n)]
for n in infos:
    p=plistlib.loads(new.read(n)); exe=n[:-10]+p['CFBundleExecutable']; groups=entitlements(new.read(exe))
    before=entitlements(old.read(exe)) if exe in a else None
    print(f'{p["CFBundleExecutable"]}: {p.get("CFBundleShortVersionString")} ({p.get("CFBundleVersion")}), App Group {groups}')
    if groups!=before or (n==root+'Info.plist' and not groups): bad.append(f'App Group {before} -> {groups}: {exe}')
v=[int(plistlib.loads(z.read(root+'Info.plist'))['CFBundleVersion']) for z in (old,new)]
if v[1]<=v[0]: bad.append(f'build number {v[0]} -> {v[1]}')
app=new.read(root+plistlib.loads(new.read(root+'Info.plist'))['CFBundleExecutable'])
for t in texts:
    if t.encode() not in app: bad.append(f'the app lacks the text: {t}')
print('\n'.join(bad) if bad else 'OK'); sys.exit(1 if bad else 0)
