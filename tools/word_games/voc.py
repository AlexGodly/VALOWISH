import json,re,numpy as np
from wordfreq import zipf_frequency as z
j=json.load(open('wink-embeddings-sg-100d-1.1.0/wink-embeddings-sg-100d.json')); v=j['vectors']
al=set(json.load(open('an-array-of-english-words-2.0.0/index.json'))); gl=json.load(open('gloss.json'))
bad={w.lower() for w in json.load(open('naughty-words-1.2.0/en.json'))}
bad|={w.lower() for w in re.findall(r"[\"']([A-Za-z]+)[\"']",open('badwords-1.0.0/array.js').read())}
ok=set('hell damn crap butt god screw poop pee kill dick hooker strip gay lesbian bloody muff tit tits weed drunk booze fat ugly pot knob snatch bust lust'.split())-{'gay','lesbian','dick','hooker','tit','tits','muff','snatch','lust','screw','poop','pee'}
bad-=ok
bad|=set('nazi nazis negro negroes rapist rape raped raping rapes slut sluts whore whores bitch bitches retard retarded fag fags gay lesbian homosexual porn pornography pornographic sexual sexually sex sexy nude naked penis vagina breast breasts genital genitals suicide suicidal genocide holocaust lynch lynching gypsy tranny incest pedophile molest molester molestation abortion cocaine heroin meth slave slaves slavery erotic erection orgasm ejaculate semen sperm prostitute prostitution prostitutes jew jews spic chink gook dyke queer coon nigger nigga niggers kike wop paki darky honky cunt twat tramp harlot concubine massacre torture terrorist terrorism'.split())
json.dump(sorted(bad),open('bad.json','w')); print(len(bad))
voc=[w for w in gl if w in al and w in v and w not in bad and len(w)>=3 and z(w,'en')>=2.9]
S=set(voc)
def infl(w):
    for a,b in [('ies','y'),('es',''),('s',''),('ed',''),('ed','e')]:
        if w.endswith(a) and len(w)-len(a)>=3 and w[:-len(a)]+b in S and not w.endswith('ss') and w not in('news','gas','bus'): return True
    return False
voc=sorted(w for w in voc if not infl(w))
M=np.array([v[w][:100] for w in voc],dtype=np.float32)
M/=np.linalg.norm(M,axis=1,keepdims=True); M-=M.mean(0)
U,s,V=np.linalg.svd(M,full_matrices=False)
M2=M-M@V[:2].T@V[:2]; M2/=np.linalg.norm(M2,axis=1,keepdims=True)
ix={w:i for i,w in enumerate(voc)}
q=np.clip(np.round(M2/0.4*127),-127,127).astype(np.int8); Q=q.astype(np.float32); Q/=np.linalg.norm(Q,axis=1,keepdims=True)
for w in 'dog beach music car school bread rain king phone forest gun football'.split():
    o=np.argsort(-(Q@Q[ix[w]])); print(w,[voc[i] for i in o[1:16]])
np.save('q.npy',q); json.dump(voc,open('voc.json','w')); print(len(voc),q.nbytes)
