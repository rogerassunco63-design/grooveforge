import ctypes as C,numpy as np,json,time,onnxruntime as ort,sys
sys.path.insert(0,'medir'); from songs import song,SONGS
L=C.CDLL('./libfeat.so'); L.gf_features_open.restype=C.c_void_p
for n,a in dict(gf_features_mel_columns=[C.c_void_p],gf_features_cqt_blocks=[C.c_void_p],gf_features_mel=[C.c_void_p,C.c_int,C.c_int,C.c_void_p],gf_features_cqt=[C.c_void_p,C.c_int,C.c_void_p],gf_features_close=[C.c_void_p]).items(): getattr(L,n).argtypes=a
L.gf_media_to_wav.argtypes=[C.c_char_p,C.c_char_p,C.c_int,C.c_int]
meta=json.load(open('btc_meta.json'))['models']
beatnet=ort.InferenceSession('beat_this_small.onnx'); nets={k:ort.InferenceSession(meta[k]['file']) for k in meta}
FR=22050*10/108/22050
def feats(name):
    L.gf_media_to_wav(('songs/%s.wav'%name).encode(),b'm.wav',22050,1); f=L.gf_features_open((C.c_char_p*1)(b'm.wav'),1)
    n=L.gf_features_mel_columns(f); m=np.zeros((n,128),'f4'); L.gf_features_mel(f,0,n,m.ctypes.data)
    b=L.gf_features_cqt_blocks(f); q=np.zeros((b,108,144),'f4')
    for i in range(b): L.gf_features_cqt(f,i,q[i].ctypes.data)
    L.gf_features_close(f); return m,q
def beats(m):
    n=len(m); bt=np.full(n,-9.,'f4'); db=bt.copy(); st=0
    while st<n:
        lo=st-6; c=np.zeros((1500,128),'f4'); a=max(lo,0); b=min(lo+1500,n); c[a-lo:b-lo]=m[a:b]
        x,y=beatnet.run(['beat','downbeat'],{'spect':c[None]}); e=min(st+1488,n); bt[st:e]=x[0][6:6+e-st]; db[st:e]=y[0][6:6+e-st]; st+=1488
    def peaks(v):
        p=[i for i in range(n) if v[i]>0 and v[i]==v[max(0,i-3):i+4].max()]; o=[]
        for i in p:
            if not o or i-o[-1]>1: o.append(i)
        return np.array(o)/50
    return peaks(bt),peaks(db)
def score(est,ref,tol=.07): 
    h=sum(1 for r in ref if len(est) and min(abs(est-r))<tol); return 2*h/(len(est)+len(ref)+1e-9)
def simp(l):
    if l in('N','X'): return None
    r,q=(l.split(':')+[''])[:2] if ':' in l else (l,''); return r,{'':'','maj':'','min':'m','maj6':'','min6':'m','min7':'m7','7':'7','maj7':'maj7','dim':'dim','dim7':'dim','hdim7':'dim','sus4':'sus4','sus2':'sus2','aug':'aug','minmaj7':'m'}[q]
def chords(net,q,bs,change=2.0):
    x=(q-meta[net]['mean'])/meta[net]['std']; lo=np.concatenate([nets[net].run(None,{'feature':b[None].astype('f4')})[0][0] for b in x]); lp=lo-np.logaddexp.reduce(lo,1,keepdims=True)
    raw=[meta[net]['labels'][i] if i<len(meta[net]['labels']) else 'N' for i in lo.argmax(1)]
    ed=np.concatenate([[0],bs,[len(lp)*FR]]); S=[]
    for a,b in zip(ed[:-1],ed[1:]):
        i=int(round(a/FR)); j=max(i+1,int(round(b/FR))); S.append(lp[i:j].sum(0) if i<len(lp) else np.zeros(lp.shape[1]))
    S=np.array(S); D=S[0]; bk=[]
    for s in S[1:]:
        best=D.argmax(); sw=D[best]-change*4; stay=D>=sw; bk.append(np.where(stay,np.arange(len(D)),best)); D=np.maximum(D,sw)+s
    p=[D.argmax()]
    for b in bk[::-1]: p.append(b[p[-1]])
    p=p[::-1]; lab=meta[net]['labels']; g=lambda i: lab[i] if i<len(lab) else 'N'
    return [(a,b,g(k)) for a,b,k in zip(ed[:-1],ed[1:],p)],raw
def acc(seg,truth):
    t=np.arange(.05,truth[-1][0]+truth[-1][1]-.2,.05); mm=fl=0; bad={}
    for x in t:
        r=next((c for a,l,c in truth if a<=x<a+l),None); e=next((c for a,b,c in seg if a<=x<b),'N'); 
        if r is None: mm+=1; fl+=1; continue
        root=r[:2] if r[1:2]=='#' else r[:1]; q=r[len(root):]; s=simp(e)
        fam=lambda q:'m' if q in('m','m7') else 'd' if q=='dim' else 's' if q.startswith('sus') else ''
        if s and s[0]==root and fam(s[1])==fam(q): mm+=1
        else: bad[(r,e)]=bad.get((r,e),0)+1
        if s and s==(root,q): fl+=1
    return mm/len(t),fl/len(t),sorted(bad.items(),key=lambda x:-x[1])[:3]
for v in (True,False):
    print('=== whole song' if v else '=== harmony only (no voice, no drums)')
    for k,d in SONGS.items():
        song(k,**(d if v else dict(d,drums=False,voice=False))); T=json.load(open('songs/%s.json'%k)); t0=time.time(); m,q=feats(k); t1=time.time(); b,db=beats(m); t2=time.time()
        if v: mainb=globals().setdefault('B',{}); mainb[k]=(b,db)
        else: b,db=B[k]
        ref=np.array(T['beats']); rdb=ref[::T['bpb']]
        r='%-10s beats %.2f down %.2f bpm %.1f/%g '%(k,score(b,ref),score(db,rdb),60/np.median(np.diff(b)) if len(b)>2 else 0,T['bpm'])
        for net in nets:
            for ch in (2.0,):
                s,raw=chords(net,q,b,ch); a=acc(s,T['chords']); r+='| %s majmin %.2f full %.2f '%(net,a[0],a[1])
        print(r,a[2],'time feat %.1f beat %.1f chord %.1f'%(t1-t0,t2-t1,time.time()-t2),flush=True)
