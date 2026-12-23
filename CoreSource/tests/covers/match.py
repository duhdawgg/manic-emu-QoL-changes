# Python twin of CoverNameMatch (ManicEmu/./Tools/Others/OnlineCoverManager.swift). Keep both the same.
import unicodedata, os
IMG={"png","jpg","jpeg","gif","webp","bmp"}
def fold(s):
    return "".join(c for c in unicodedata.normalize("NFKD", s) if not unicodedata.combining(c))
def strip_ext(n):
    b,e=os.path.splitext(n)
    return b if e[1:].lower() in IMG else n
FILLER={"the","version"}
def parts(name, foldit):
    t=set();q=set();cur="";d=0;order=[]
    s=strip_ext(name).lower()
    if foldit: s=fold(s)
    def flush():
        nonlocal cur
        if cur:
            (t if d==0 else q).add(cur)
            if d==0: order.append(cur)
        cur=""
    for ch in s:
        if ch in "([": flush(); d+=1
        elif ch in ")]": flush(); d=max(0,d-1)
        elif ch.isalpha() or ch.isdigit(): cur+=ch
        else: flush()
    flush(); return t,q,"".join(w for w in order if w not in FILLER)
def score(qp,fp):
    qt,qq,qc=qp; ft,fq,fc=fp
    if qc and qc==fc: return 100
    if not ((qt|qq)&(ft|fq)): return 0
    if qt==ft and qt: return 100
    if qt and qt<=ft: return 100*(len(qt)/len(ft))**0.35
    if ft and ft<=qt:
        if len(ft)==1: return 0
        return 100*(len(ft)/len(qt))**0.25
    if not ft: return 0
    c=len(ft&qt)/len(ft); return 100*c*c
def camel(n):
    r=""
    for i,c in enumerate(n):
        if i>0:
            p=n[i-1]; nx=n[i+1] if i+1<len(n) else ""
            if (p.islower() and c.isupper()) or (p.isalpha() and c.isdigit()) or (p.isdigit() and c.isalpha()) or (p.isupper() and c.isupper() and nx.islower()): r+=" "
        r+=c
    return r
BAD={"demo","kiosk","beta","proto","sample","debug"}
def bad(q): return 1 if q&BAD else 0
def query_parts(query,foldit):
    t,q,c=parts(query,foldit)
    kept={w for w in t if not (w.isdigit() and len(w)>=3)}
    return (kept if kept else t),q,c
def region(q):
    for i,r in enumerate(("usa","world","europe")):
        if r in q: return i
    return 3
def ranked(query, names, foldit):
    qp=query_parts(query,foldit)
    if not qp[0] and not qp[1]: return []
    m=[]
    for n in names:
        fp=parts(n,foldit); s=score(qp,fp)
        if s>70: m.append((-s,-len(qp[1]&fp[1]),bad(fp[1]),region(fp[1]),len(n),n,s))
    m.sort(); return [(x[5],round(x[6],1)) for x in m]
def candidates(query,names,foldit=True):
    r=ranked(query,names,foldit)
    if r: return r
    c=camel(query)
    return ranked(c,names,foldit) if c!=query else []
