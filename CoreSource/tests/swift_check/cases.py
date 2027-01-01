# cases.py <old tree> <new tree>: enums that got a new case, and every switch without a default that named all the old
# ones (it compiled, so it had to): does it name the new one too?
import re,os,sys

def blank(s):
    """Comments and strings become spaces; the lines stay."""
    out=[]; i=0; n=len(s); sp=lambda t: re.sub(r'[^\n]',' ',t)
    while i<n:
        if s.startswith('//',i): j=s.find('\n',i); j=n if j<0 else j; out.append(sp(s[i:j])); i=j
        elif s.startswith('/*',i): j=s.find('*/',i); j=n if j<0 else j+2; out.append(sp(s[i:j])); i=j
        elif s.startswith('"""',i): j=s.find('"""',i+3); j=n if j<0 else j+3; out.append(sp(s[i:j])); i=j
        elif s[i]=='"':
            j=i+1; depth=0
            while j<n and (depth or s[j] not in '"\n'):
                if s.startswith('\\(',j): depth+=1; j+=2; continue
                if s[j]=='\\': j+=2; continue
                if depth: depth+=(s[j]=='(')-(s[j]==')')
                j+=1
            out.append('"'+sp(s[i+1:j])+'"'); i=j+1
        else: out.append(s[i]); i+=1
    return ''.join(out)

def body(s,i):
    """The text between the brace at i and its partner, and the same without what's in braces inside it."""
    depth=0; top=[]
    for j in range(i,len(s)):
        if s[j]=='{': depth+=1
        elif depth==1 and s[j]!='}': top.append(s[j])
        if s[j]=='}':
            depth-=1
            if not depth: break
    return ''.join(top)

def read(root):
    texts={}
    for d,_,fs in os.walk(root):
        for f in fs:
            if f.endswith('.swift'): p=os.path.join(d,f); texts[p[len(root.rstrip('/'))+1:]]=blank(open(p,encoding='utf-8',errors='replace').read())
    return texts

def enums(texts):
    out={}
    for f,s in texts.items():
        for m in re.finditer(r'\benum\s+(\w+)[^{};()]*\{',s):
            names=set()
            for c in re.finditer(r'(?m)^\s*(?:indirect\s+)?case\s+((?:[^\n]*,[ \t]*\n(?:\s*\n)*)*[^\n]*)',body(s,m.end()-1)):
                t=c[1]
                while re.search(r'\([^()]*\)',t): t=re.sub(r'\([^()]*\)','',t)
                names|={x.split('=')[0].strip().strip('`') for x in re.split(r'[,\n]',t)}
            names={x for x in names if re.fullmatch(r'\w+',x)}
            if names: out.setdefault((f,m[1]),set()).update(names)
    return out

old,new=read(sys.argv[1]),read(sys.argv[2]); before,after=enums(old),enums(new); bad=0
grown={k:(before[k],after[k]-before[k]) for k in after if k in before and after[k]-before[k]}
switches=[]
for f,s in new.items():
    for m in re.finditer(r'\bswitch\b[^{\n]*\n?\s*\{',s):
        t=body(s,m.end()-1)
        if re.search(r'\bdefault\s*:',t): continue
        labels={x for c in re.finditer(r'\bcase\b([^:]*):',t) for x in re.findall(r'(?<![\w)\]])\.`?(\w+)`?',c[1])}
        switches.append((f,s.count('\n',0,m.start())+1,labels))
for (f,name),(was,added) in sorted(grown.items()):
    full=0
    for g,line,labels in switches:
        if was<=labels:
            missing=added-labels; full+=not missing
            if missing: bad=1; print(f'MISSING in the switch at {g}:{line}: {name}.{", ".join(sorted(missing))}')
    print(f'enum {name}: new {", ".join(sorted(added))}; {full} switches without a default name it')
sys.exit(bad)
