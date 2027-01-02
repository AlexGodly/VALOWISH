import json,re,random,collections,glob,time,sys
from wordfreq import zipf_frequency as zf
R=random.Random(7)
bad=set(json.load(open('bad.json')))
own=dict(x.split('|') for l in open('clues.txt') for x in l.strip().split(';'))
off={}
for p in ['noun','verb','adj','adv']:
    for l in open(glob.glob('wordnet-db*/dict/data.'+p)[0],errors='ignore'):
        if l[0]!=' ': off[(p,l[:8])]=(l.split('|',1)[1].strip(),[x.lower() for x in l.split()[4:4+2*int(l.split()[3],16):2]])
P={'1':'noun','2':'verb','3':'adj','4':'adv','5':'adj'}; best={}
for l in open(glob.glob('wordnet-db*/dict/index.sense')[0],errors='ignore'):
    k,o,n,c=l.split(); w,r=k.split('%')
    if not re.fullmatch('[a-z]{3,13}',w) or n!='1': continue
    c=int(c)+(0.5 if r[0]=='1' else 0)
    if w not in best or c>best[w][0]: best[w]=(c,P[r[0]],o)
def clue(w):
    if w in own: return own[w]
    c,p,o=best[w]; g,syn=off[(p,o)]
    g=re.sub(r'\([^)]*\)','',g).split(';')[0]; g=re.sub(r'\s+',' ',g).strip(' ,:')
    st=w[:max(4,len(w)-3)]
    if len(g)<8 or len(g)>64 or ' ,' in g or 'etc' in g or st in g.lower() or '"' in g: 
        s=[x.replace('_',' ') for x in syn if x!=w and st not in x and '_' not in x and zf(x,'en')>=3.3]
        if not s: return None
        g='Another word for '+s[0]
    if any(re.search(r'\b'+b+r'\b',g.lower()) for b in bad): return None
    return g[0].upper()+g[1:]
W={w:clue(w) for w in best if w not in bad and zf(w,'en')>=3.25}
W={w:c for w,c in W.items() if c}; W={w:c for w,c in W.items() if re.search('[aeiouy]',w) and not re.fullmatch('[ivxlc]+',w) and w not in ('satan','mph','etc','usa','dna')}; W.update(own)
print('words',len(W)); 
for w in []: print('  ',w,'-',W[w])
def index(ws):
    ix=collections.defaultdict(set); by=collections.defaultdict(set)
    for w in ws:
        by[len(w)].add(w)
        for i,c in enumerate(w): ix[(len(w),i,c)].add(w)
    return by,ix
def slots(n,bl):
    s=[]
    for r in range(n):
        for d in (0,1):
            run=[]
            for c in range(n+1):
                x=(r,c) if d==0 else (c,r)
                if c<n and x not in bl: run.append(x)
                else:
                    if len(run)>=3: s.append((d,tuple(run)))
                    run=[]
    return s
def covered(n,bl,S):
    a={x for d,c in S for x in c}
    return all((r,c) in bl or (r,c) in a for r in range(n) for c in range(n))
def fill(n,S,by,ix,use,limit):
    g={};t=[limit];used=set()
    cells=collections.defaultdict(list)
    for i,(d,c) in enumerate(S):
        for x in c: cells[x].append(i)
    def cand(i):
        c=S[i][1]; s=None
        for k,x in enumerate(c):
            if x in g:
                q=ix.get((len(c),k,g[x]),set()); s=q if s is None else s&q
                if not s: return s
        return by[len(c)] if s is None else s
    done=set()
    def go():
        t[0]-=1
        if t[0]<0: return None
        if len(done)==len(S): return True
        bi=None;bc=None
        for i in range(len(S)):
            if i in done: continue
            c=cand(i)
            if bc is None or len(c)<len(bc): bi,bc=i,c
            if not c: return False
        l=[w for w in bc if w not in used]; R.shuffle(l); l=sorted(l[:60],key=lambda w:use[w]+R.random()+(0 if w in own else 1.5))[:14]
        for w in l:
            new=[x for x in S[bi][1] if x not in g]
            for x,ch in zip(S[bi][1],w): g[x]=ch
            done.add(bi);used.add(w)
            r=go()
            if r or r is None: return r
            done.discard(bi);used.discard(w)
            for x in new: del g[x]
        return False
    return (g,used) if go() else None
def pack(n,bl,S,g):
    num={};k=0;A=[];D=[]
    st={(d,c[0]):c for d,c in S}
    for r in range(n):
        for c in range(n):
            if any((d,(r,c)) in st for d in(0,1)):
                k+=1
                for d in (0,1):
                    if (d,(r,c)) in st: (A if d==0 else D).append([k,W[''.join(g[x] for x in st[(d,(r,c))])]])
    return [''.join('#' if (r,c) in bl else g[(r,c)] for r in range(n) for c in range(n)),[a[1] for a in A],[a[1] for a in D]]
def make(n,pats,words,count,limit,secs):
    by,ix=index(words); use=collections.Counter(); res=[];t0=time.time()
    while len(res)<count and time.time()-t0<secs:
        bl=pats(); S=slots(n,bl)
        if not covered(n,bl,S): continue
        r=fill(n,S,by,ix,use,limit)
        if r:
            for w in r[1]: use[w]+=1
            res.append(pack(n,bl,S,r[0]))
    print(n,len(res),round(time.time()-t0),use.most_common(4),flush=True); return res
def mini():
    return R.choice([{(0,0),(4,4)},{(0,4),(4,0)},{(0,0),(0,4),(4,0),(4,4)},{(0,0),(0,1),(4,3),(4,4)},{(0,3),(0,4),(4,0),(4,1)},{(0,0),(1,0),(3,4),(4,4)},{(2,2)}|{(0,0),(4,4),(0,4),(4,0)} if 0 else {(0,0),(4,4),(0,4),(4,0)}])
def sym(n,k):
    def f():
        bl=set()
        while len(bl)<k:
            x=(R.randrange(n),R.randrange(n)); bl|={x,(n-1-x[0],n-1-x[1])}
            # no short runs
            for r in range(n):
                for d in (0,1):
                    run=0
                    for c in range(n+1):
                        y=(r,c) if d==0 else (c,r)
                        if c<n and y not in bl: run+=1
                        else:
                            if 0<run<3: bl=set(); 
                            run=0
        return bl
    return f
def lattice(n):
    def f():
        bl={(r,c) for r in range(1,n,2) for c in range(1,n,2)}
        for _ in range(200):
            x=(R.randrange(n),R.randrange(n))
            if (x[0]+x[1])%2==0 or x in bl: continue
            b2=bl|{x,(n-1-x[0],n-1-x[1])}
            ok=True
            for r in range(0,n,2):
                for d in(0,1):
                    run=0
                    for c in range(n+1):
                        y=(r,c) if d==0 else (c,r)
                        if c<n and y not in b2: run+=1
                        else:
                            if 0<run<3: ok=False
                            run=0
            free={(r,c) for r in range(n) for c in range(n)}-b2; s=[next(iter(free))];seen=set(s)
            while s:
                a,b=s.pop()
                for q in((a+1,b),(a-1,b),(a,b+1),(a,b-1)):
                    if q in free and q not in seen: seen.add(q);s.append(q)
            if ok and len(seen)==len(free) and len(b2)-(n//2)**2<(8 if n==9 else 24): bl=b2
        # only 3 to 10 letters
        return bl
    return f
sw=[w for w in W if len(w)<=5 and (w in own or zf(w,'en')>=3.7)]
import bisect
def make2(count,secs):
    by3=[w for w in sw if len(w)==3]; 
    use=collections.Counter(); res=[];t0=time.time()
    pre=collections.defaultdict(set); S5={w for w in sw if len(w)==5}; by=collections.defaultdict(list)
    for w in sw:
        by[len(w)].append(w)
        for k in range(len(w)+1): pre[len(w)].add(w[:k])
    while len(res)<count and time.time()-t0<secs:
        bl=mini(); S=slots(5,bl); g={}; used=[]
        rows=[c for d,c in S if d==0]; cols={}
        for d,c in S:
            if d==1:
                for k,x in enumerate(c): cols[x]=(c,k)
        t=[6000]
        def go(r):
            t[0]-=1
            if t[0]<0: return None
            if r==len(rows): return True
            c=rows[r]; l=by[len(c)]
            # next letters each column allows
            L=[w for w in l if w not in used and all(x not in cols or ''.join(g[y] for y in cols[x][0][:cols[x][1]])+ch in pre[len(cols[x][0])] for x,ch in zip(c,w))]
            L=sorted(R.sample(L,min(40,len(L))),key=lambda w:use[w]*.7+R.random()+(0 if w in own else .6))
            for w in L[:12]:
                for x,ch in zip(c,w): g[x]=ch
                used.append(w)
                k=go(r+1)
                if k or k is None: return k
                used.pop()
            return False
        if not go(0): continue
        ws=used+[''.join(g[x] for x in c) for d,c in S if d==1]
        if len(set(ws))<len(ws) or sum(w in own for w in ws)<len(ws)*.5 or any(use[w]>=9 for w in ws): continue
        for w in ws: use[w]+=1
        res.append(pack(5,bl,S,g))
    print('mini',len(res),round(time.time()-t0),use.most_common(5),flush=True); return res
a=make2(400,420)
b=make(9,lattice(9),[w for w in W if len(w)<=9 and zf(w,'en')>=3.4],370,3000,120)
c=make(13,lattice(13),[w for w in W if len(w)<=13],370,2500,200)
json.dump({'v':1,'mini':a,'midi':b,'full':c},open('out/cross.json','w'),separators=(',',':'),ensure_ascii=False)
for n,l in((5,a),(9,b),(13,c)):
    if l:
        for i in range(n): print(l[0][0][i*n:i*n+n])
        print(l[0][1][:5],len(l[0][1]),len(l[0][2]))
