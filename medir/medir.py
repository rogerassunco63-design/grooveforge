import subprocess, time, resource, wave, numpy as np, mido, onnxruntime as ort
SR=44100
def midi(name, notes, prog, ch=0):
    m=mido.MidiFile(ticks_per_beat=480); t=mido.MidiTrack(); m.tracks.append(t)
    t.append(mido.MetaMessage('set_tempo',tempo=mido.bpm2tempo(100)))
    if ch!=9: t.append(mido.Message('program_change',program=prog,channel=ch))
    ev=[]
    for s,d,k,v in notes: ev+=[(s,1,k,v),(s+d,0,k,0)]
    ev.sort(key=lambda e:(e[0],e[1])); last=0
    for b,on,k,v in ev:
        t.append(mido.Message('note_on' if on else 'note_off',note=k,velocity=v,channel=ch,time=int((b-last)*480))); last=b
    m.save(name+'.mid')
    subprocess.run(['fluidsynth','-ni','-g','0.6','-r',str(SR),'-F',name+'.wav','assets/soundfonts/default.sf2',name+'.mid'],check=True,capture_output=True)
    w=wave.open(name+'.wav'); a=np.frombuffer(w.readframes(w.getnframes()),np.int16).reshape(-1,2).T/32768
    return a.astype(np.float32)
prog=[(57,[57,60,64]),(53,[53,57,60]),(48,[52,55,60]),(55,[55,59,62])]
beats=48
dr=[];ba=[];pi=[];gu=[]
for b in range(beats):
    root,ch=prog[(b//4)%4]
    dr+=[(b,.2,36 if b%2==0 else 38,110),(b,.1,42,80),(b+.5,.1,42,70)]
    ba+=[(b,.45,root-24,100),(b+.5,.4,root-24+(12 if b%4==3 else 0),90)]
    if b%2==0: pi+=[(b,1.8,k,85) for k in ch]
    gu+=[(b+.5,.4,k+12,80) for k in ch[:2]]
src={'drums':midi('d',dr,0,9),'bass':midi('b',ba,33),'piano':midi('p',pi,0),'guitar':midi('g',gu,25)}
n=SR*28; src={k:np.pad(v,((0,0),(0,max(0,n-v.shape[1]))))[:,:n] for k,v in src.items()}
mix=sum(src.values()); g=.9/np.abs(mix).max(); mix*=g; src={k:v*g for k,v in src.items()}
names=['drums','bass','other','vocals','guitar','piano']; N=343980
def rss(): return resource.getrusage(resource.RUSAGE_SELF).ru_maxrss//1024
for threads,arena in [(4,False),(2,False),(4,True)]:
    o=ort.SessionOptions(); o.intra_op_num_threads=threads; o.enable_cpu_mem_arena=arena; o.enable_mem_pattern=arena
    t=time.time(); s=ort.InferenceSession('m.onnx',o)
    print('threads',threads,'arena',arena,'load %.1fs'%(time.time()-t),'rss',rss(),'MB',flush=True)
    st=N*3//4; tr=N//4; w=np.ones(N,np.float32); w[:tr]=np.linspace(0,1,tr); w[-tr:]=w[:tr][::-1]
    out=np.zeros((6,2,n+N),np.float32); wt=np.zeros(n+N,np.float32); ts=[]
    for i in range(0,n,st):
        c=mix[:,i:i+N]; c=np.pad(c,((0,0),(0,N-c.shape[1])))
        t=time.time(); y=s.run(None,{'mix':c[None]})[0][0]; ts.append(time.time()-t)
        out[:,:,i:i+N]+=y*w; wt[i:i+N]+=w
        if not arena and i>=st: break
    print('  s per window', ['%.1f'%x for x in ts],'time/length %.2f'%(np.mean(ts)/(st/SR)),'rss',rss(),'MB',flush=True)
    if arena:
        print([(i.name,i.shape,i.type) for i in s.get_inputs()],[(i.name,i.shape) for i in s.get_outputs()])
        out=out[:,:,:n]/np.maximum(wt[:n],1e-8)
        for i,k in enumerate(names):
            e=out[i]; r=src.get(k)
            lv=20*np.log10(np.sqrt((e**2).mean())+1e-9)
            if r is None: print('  %-7s should be silent: %.1f dBFS'%(k,lv))
            else: print('  %-7s SDR %.1f dB, level %.1f'%(k,10*np.log10((r**2).sum()/((r-e)**2).sum()),lv))
        res=mix-out.sum(0); print('  sum of stems vs mix: %.1f dB'%(10*np.log10((mix**2).sum()/(res**2).sum())))
