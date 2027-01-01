# compare.py files <workdir>: the file lists for run.sh. compare.py errors <workdir>: what's wrong in the changed code.
import re,os,sys,collections,subprocess
mode,W=sys.argv[1:3]
APP='ManicEmu/ManicEmu/Sources/'; DC='Dependencies/DeltaCore/DeltaCore/'
changed=collections.defaultdict(set); f=None
for l in open(W+'/diff',encoding='utf-8',errors='replace'):
    if l.startswith('+++ '): f=l[6:].strip() if l.startswith('+++ b/') else None
    m=re.match(r'^@@ -\S+ \+(\d+)(?:,(\d+))? @@',l)
    if m and f: changed[f]|=set(range(int(m[1]),int(m[1])+int(m[2] or 1)))
for f in open(W+'/untracked').read().split('\n'):
    if f: changed[f]|=set(range(1,10**5))

def write(name,lines): open(f'{W}/{name}','w').write('\n'.join(lines)+('\n' if lines else ''))

if mode=='files':
    for side in ('old','new'):
        root=f'{W}/{side}/'; files=[]
        for d,_,fs in os.walk(root): files+=[os.path.join(d,x) for x in fs if x.endswith('.swift')]
        write(side+'.deltacore',sorted(x for x in files if x.startswith(root+DC)))
        # what the sideload target compiles
        s=open(root+'ManicEmu/ManicEmu.xcodeproj/project.pbxproj',encoding='utf-8').read()
        target=re.search(r'name = ManicEmuSideload;',s); start=s.rindex('isa = PBXNativeTarget',0,target.start())
        sources=re.search(r'([0-9A-F]{24}) /\* Sources \*/',s[start:]).group(1)
        names=set(re.findall(r'/\* (\S.*?\.swift) in Sources \*/',re.search(sources+r' /\* Sources \*/ = \{.*?files = \((.*?)\);',s,re.S).group(1)))
        app=sorted(x for x in files if x.startswith(root+APP) and os.path.basename(x) in names)
        write(side+'.app',app)
        mine=[x for x in app if x[len(root):] in changed]
        write(side+'.part1',mine[::2]); write(side+'.part2',mine[1::2])
        if side=='new':
            for g in changed:
                if g.startswith(APP) and os.path.exists(root+g) and root+g not in app: print('NOT IN THE PROJECT:',g)
    sys.exit()

def load(side):
    out=set()
    for i in '012':
        t=open(f'{W}/{side}.{i}.txt',errors='replace').read()
        if 'Stack dump' in t: print(f'the compiler crashed on the {side} code (group {i}): not everything was checked')
        for l in t.split('\n'):
            m=re.match(r'^(/\S.*?\.swift):(\d+):(\d+): error: (.*)$',l)
            if m and m[4]=='Objective-C interoperability is disabled': continue # @objc: only on Linux
            if m and m[1].startswith(f'{W}/{side}/'): out.add((m[1][len(f'{W}/{side}/'):],int(m[2]),m[4]))
    return out
old,new=load('old'),load('new'); bad=0
print(f'{len(changed)} changed files; errors because of the stand-ins: {len(old)} before, {len(new)} now')
for f,i,x in sorted(new):
    if i in changed.get(f,()):
        bad+=1; line=open(f'{W}/new/{f}',encoding='utf-8',errors='replace').read().split('\n')[i-1].strip()
        print(f'CHANGED LINE {f}:{i}: {x}\n    {line[:160]}')
a=collections.Counter((f,x) for f,i,x in old); b=collections.Counter((f,x) for f,i,x in new if i not in changed.get(f,()))
for (f,x),c in sorted(b.items()):
    if c>a[(f,x)]: bad+=1; print(f'NEW ELSEWHERE {f}: {x} (lines {[i for g,i,y in sorted(new) if (g,y)==(f,x)][:8]})')
unseen=collections.defaultdict(set); said={(f,i) for f,i,x in new}
for i in '12':
    for l in open(f'{W}/new.{i}.unseen') if os.path.exists(f'{W}/new.{i}.unseen') else ():
        m=re.search(r'location=(/\S+?\.swift):(\d+):',l); f=m[1][len(f'{W}/new/'):]
        if int(m[2]) in changed.get(f,()) and (f,int(m[2])) not in said: unseen[f].add(int(m[2]))
for f,lines in sorted(unseen.items()): print(f'NOT LOOKED AT {f}: lines {", ".join(map(str,sorted(lines)))}')
# a switch that misses a new case isn't reported in a function with stand-in errors: checked by name instead
r=subprocess.run([sys.executable,os.path.join(os.path.dirname(os.path.abspath(__file__)),'cases.py'),W+'/old',W+'/new'],capture_output=True,text=True)
print(r.stdout.strip()); bad+=r.returncode
print('FAILED' if bad else 'OK: nothing wrong on the changed lines'); sys.exit(1 if bad else 0)
