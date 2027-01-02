import json,re,random,sys,itertools,collections,numpy as np,time
from wordfreq import zipf_frequency as zf
R=random.Random(46)
al=set(json.load(open('an-array-of-english-words-2.0.0/index.json'))); bad=set(json.load(open('bad.json'))); gl=json.load(open('gloss.json')); voc=json.load(open('voc.json')); q=np.load('q.npy')
z={}
def f(w):
    if w not in z: z[w]=zf(w,'en')
    return z[w]
def dirty(w): return w in bad or any(w==b+s for b in bad for s in ('s','es','er','ers','ing','ed') if w.startswith(b))
al={w for w in al if 2<=len(w)<=15 and not dirty(w)}
out=lambda n,o:open('out/'+n,'w').write(o if isinstance(o,str) else json.dumps(o,separators=(',',':'),ensure_ascii=False))
what=sys.argv[1:] 
V=set(voc)
def lemma(w): return w in gl
if 'five' in what:
    def infl(w): return (w.endswith('s') and not w.endswith('ss') and w[:-1] in al) or (w.endswith('ed') and (w[:-1] in al or w[:-2] in al) )
    ans=[w for w in al if len(w)==5 and f(w)>=3.55 and lemma(w) and not infl(w)]; R.shuffle(ans)
    names=set('paris texas china james jesus david henry maria harry peter japan india simon chris roger jones smith brown louis'.split())-{'china','brown'}
    ans=[w for w in ans if w not in names]
    out('five.json',{'v':1,'answers':''.join(ans),'allowed':''.join(sorted(w for w in al if len(w)==5 and w not in set(ans)))}); print('five',len(ans),ans[:60])
if 'dict' in what:
    out('words.txt','\n'.join(sorted(al))); common=sorted(w for w in al if f(w)>=2.7); out('common.txt','\n'.join(common)); print('dict',len(al),len(common))
if 'mean' in what:
    import glob
    good={5,6,13,20,17,27,19,15,8,25}  # lexnames by sense below
    first={}
    lex={}
    for l in open(glob.glob('wordnet-db*/dict/data.noun')[0],errors='ignore'):
        if l[0]==' ':continue
        lex[l[:8]]=int(l.split()[1])
    for l in open(glob.glob('wordnet-db*/dict/index.noun')[0],errors='ignore'):
        if l[0]==' ':continue
        t=l.split(); off=[x for x in t if re.fullmatch(r'\d{8}',x)]; first[t[0]]=lex.get(off[0]) if off else None
    # animal 05 artifact 06 food 13 plant 20 object 17 substance 27 phenomenon 19 location 15 body 08
    sec=[w for w in voc if first.get(w) in good and f(w)>=3.75 and len(w)>=3]
    extra='music dance school family doctor teacher king queen winter summer spring birthday wedding holiday friend baby soldier pilot farmer artist actor singer writer poet hero ghost pirate king prince magic dream sleep hunger money market war peace law crime prison police army sport football tennis boxing chess game puzzle story novel poem movie theater comedy language history science math art religion color red blue green yellow'.split()
    sec=sorted(set(sec)|{w for w in extra if w in V})
    drop=set('thing stuff object item product unit set piece lot head face back front side top bottom end part kind form line point place area space center middle north south east west base section range field post cover model series system device material source supply net link stock bar case key mark master double match sign strip track works general'.split())
    sec=[w for w in sec if w not in drop]; R.shuffle(sec)
    import base64
    ix={w:i for i,w in enumerate(voc)}
    out('meaning.json',{'v':1,'dim':100,'words':' '.join(voc),'secrets':[ix[w] for w in sec],'vec':base64.b64encode(q.tobytes()).decode()}); print('meaning',len(sec),sec[:100])
if 'groups' in what:
    G=[]
    for l in open('groups.txt'):
        if l.strip():
            d,t,w=l.strip().split('|'); G.append((d,t,w.split()))
    def make(pools,n):
        res=[];use=collections.Counter()
        t0=time.time()
        while len(res)<n and time.time()-t0<60:
            m=[min(R.sample(p,min(6,len(p))),key=lambda i:use[i]+R.random()) for p in pools]
            if len(set(m))<4: continue
            pick=[R.sample(G[i][2],4) for i in m]; al16=sum(pick,[])
            if len(set(al16))<16: continue
            # a word fits only its own group, and no title gives one away
            if any(w in G[j][2] for a,i in enumerate(m) for w in pick[a] for j in m if j!=i): continue
            for i in m: use[i]+=1
            res.append([[G[i][1]]+p for i,p in zip(m,pick)])
        return res
    P=lambda *d:[i for i,g in enumerate(G) if g[0] in d]
    a=make([P('1'),P('1','2'),P('2'),P('3')],800); b=make([P('S1'),P('S1'),P('S2'),P('S2','S3')],400)
    out('groups.json',{'v':1,'all':a,'sports':b}); print('groups',len(a),len(b)); print(a[0],b[0])
if 'bee' in what:
    W=[w for w in al if len(w)>=4 and f(w)>=2.35 and 's' not in w and len(set(w))<=7]
    by=collections.defaultdict(list)
    for w in W: by[frozenset(w)].append(w)
    pan=[k for k in by if len(k)==7 and any(f(w)>=3 for w in by[k])]; R.shuffle(pan); res=[]
    ks=list(by)
    for p in pan:
        sub=[k for k in ks if k<=p]; best=[]
        for c in p:
            l=sorted(w for k in sub if c in k for w in by[k])
            if 22<=len(l)<=55: best.append((c,l))
        if best:
            c,l=R.choice(best); res.append([c+''.join(sorted(p-{c})),' '.join(l)])
        if len(res)==500: break
    out('bee.json',{'v':1,'all':res}); print('bee',len(pan),len(res),res[0])
if 'box' in what:
    W=[w for w in al if 4<=len(w)<=9 and f(w)>=3.5 and all(a!=b for a,b in zip(w,w[1:]))]
    R.shuffle(W); st=collections.defaultdict(list)
    for w in W: st[w[0]].append(w)
    res=[]
    for a in W:
        for b in R.sample(st[a[-1]],min(60,len(st[a[-1]]))):
            L=set(a)|set(b)
            if len(L)!=12: continue
            pairs={frozenset(x) for w in (a,b) for x in zip(w,w[1:])}
            l=list(L)
            for _ in range(300):
                R.shuffle(l); sides=[set(l[i:i+3]) for i in range(0,12,3)]
                if not any(p<=s for p in pairs for s in sides): res.append([''.join(l),a+' '+b]); break
            else: continue
            break
        if len(res)==500: break
    out('box.json',{'v':1,'all':res}); print('box',len(res),res[:3])
if 'strands' in what:
    Rw,C=8,6
    nb=[[ (r+a)*C+c+b for a in(-1,0,1) for b in(-1,0,1) if (a or b) and 0<=r+a<Rw and 0<=c+b<C] for r in range(Rw) for c in range(C)]
    def comps(free):
        seen=set();o=[]
        for x in free:
            if x in seen: continue
            st=[x];seen.add(x);n=0
            while st:
                y=st.pop();n+=1
                for k in nb[y]:
                    if k in free and k not in seen: seen.add(k);st.append(k)
            o.append(n)
        return o
    def sums(ls):
        s={0}
        for l in ls: s|={a+l for a in s}
        return s
    def path(free,n,start,ok,t):
        p=[start];used={start}
        def go():
            t[0]-=1
            if t[0]<0: return False
            if len(p)==n: return ok(p)
            k=[x for x in nb[p[-1]] if x in free and x not in used]
            R.shuffle(k); k.sort(key=lambda x:sum(1 for y in nb[x] if y in free and y not in used)+R.random()*2)
            for x in k:
                # no crossing of its own diagonal
                p.append(x);used.add(x)
                if go(): return True
                p.pop();used.discard(x)
            return False
        return p if go() else None
    def board(sp,words):
        L=[len(w) for w in words]
        for _ in range(40):
            tb=len(sp)>=8 and R.random()<.5
            starts=list(range(C)) if tb else list(range(0,48,C))
            s=R.choice(starts)
            end=(lambda p:p[-1]>=42) if tb else (lambda p:p[-1]%C==5)
            p=path(set(range(48)),len(sp),s,end,[3000])
            if not p: continue
            free=set(range(48))-set(p)
            if any(c not in sums(L) for c in comps(free)): continue
            t=[1500]
            def fill(free,left,acc):
                if not left: return acc
                t[0]-=1
                if t[0]<0: return None
                x=min(free,key=lambda y:(sum(1 for k in nb[y] if k in free),y))
                for w in R.sample(left,len(left)):
                    for _ in range(3):
                        pp=path(free,len(w),x,lambda p:True,[60])
                        if not pp: break
                        fr=free-set(pp); rest=[a for a in left if a is not w]; sm=sums([len(a) for a in rest])
                        if all(c in sm for c in comps(fr)):
                            a=fill(fr,rest,acc+[(w,pp if R.random()<.5 else pp)])
                            if a: return a
                return None
            a=fill(free,words,[])
            if a: return [(sp,p)]+a
    res=[];T=[l.strip().split('|') for l in open('themes.txt') if l.strip()]
    for rnd in range(5):
        for sp,clue,ws in T:
            ws=[w for w in ws.split() if len(w)>=4 and w.upper() not in sp]; need=48-len(sp); ok=None; t0=time.time()
            cand=[c for n in range(5,9) for c in itertools.combinations(ws,n) if sum(map(len,c))==need]; R.shuffle(cand)
            for c in cand[:25]:
                ok=board(sp.lower(),list(c))
                if ok or time.time()-t0>6: break
            if ok:
                g=['?']*48
                for w,p in ok:
                    for ch,x in zip(w,p): g[x]=ch
                assert '?' not in g
                res.append([clue,''.join(g)]+[w+' '+' '.join(map(str,p)) for w,p in ok])
            elif rnd==0: print('no board',sp,len(cand))
        print(rnd,len(res),flush=True)
    R.shuffle(res)
    # the same theme not twice in a row of 60
    seen=collections.defaultdict(int); res.sort(key=lambda r:0); by=collections.defaultdict(list)
    for r in res: by[r[2].split()[0]].append(r)
    o=[]
    while any(by.values()):
        k=[x for x in by if by[x]]; R.shuffle(k); o+=[by[x].pop() for x in k]
    out('strands.json',{'v':1,'all':o}); print('strands',len(o)); 
    for i in range(0,48,6): print(o[0][1][i:i+6])
    print(o[0])
