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

import ctypes as C
names=['drums','bass','other','vocals','guitar','piano']; NN=343980
L=C.CDLL('./libstems.so'); L.gf_stems_open.restype=C.c_void_p
for f,a in dict(gf_stems_next=[C.c_void_p]*3,gf_stems_add=[C.c_void_p]*3,gf_stems_close=[C.c_void_p],gf_stems_windows=[C.c_void_p]).items(): getattr(L,f).argtypes=a
def wr(p,a):
    w=wave.open(p,'wb'); w.setnchannels(2); w.setsampwidth(2); w.setframerate(SR); w.writeframes((a.T*32767).round().astype('<i2').tobytes()); w.close()
def rd(p):
    w=wave.open(p); return np.frombuffer(w.readframes(w.getnframes()),'<i2').reshape(-1,2).T/32767
wr('mix.wav',mix)
def sess(f,t=4,none=False):
    o=ort.SessionOptions(); o.intra_op_num_threads=t; o.enable_cpu_mem_arena=False; o.enable_mem_pattern=False
    if none: o.graph_optimization_level=ort.GraphOptimizationLevel.ORT_DISABLE_ALL
    return ort.InferenceSession(f,o)
ref=sess('a.onnx',none=True).run(None,{'mix':mix[None,:,:NN]})[0][0]
def db(a,b): return 10*np.log10((a**2).sum()/((a-b)**2).sum()+1e-12)
for f in ('b.onnx','c.onnx'):
    s=sess(f); N=s.get_inputs()[0].shape[2]; F=L.gf_stems_columns(N)
    outs=(C.c_char_p*6)(*[(k+'.wav').encode() for k in names]); g=L.gf_stems_open(b'mix.wav',outs,N)
    a=np.zeros((1,2,N),'f4'); sp=np.zeros((1,2,2048,F,2),'f4'); t0=time.time(); tn=0; k=0
    while L.gf_stems_next(g,a.ctypes.data,sp.ctypes.data):
        t=time.time(); fr,tm=s.run(['freq','time'],{'mix':a,'spec':sp}); tn+=time.time()-t
        if k==0 and N==NN:
            print('first window vs original model:'); one=(C.c_char_p*6)(*[(k2+'1.wav').encode() for k2 in names]); wr('w.wav',mix[:,:NN]); g1=L.gf_stems_open(b'w.wav',one,N); L.gf_stems_next(g1,a.ctypes.data,sp.ctypes.data)
            fr=np.ascontiguousarray(fr); tm=np.ascontiguousarray(tm); L.gf_stems_add(g1,fr.ctypes.data,tm.ctypes.data); L.gf_stems_close(g1)
            for i,n1 in enumerate(names): print('   %-7s largest difference %.5f, agreement %.1f dB'%(n1,abs(rd(n1+'1.wav')-ref[i]).max(),db(ref[i],rd(n1+'1.wav'))))
        fr=np.ascontiguousarray(fr); tm=np.ascontiguousarray(tm); assert L.gf_stems_add(g,fr.ctypes.data,tm.ctypes.data); k+=1
    w=L.gf_stems_windows(g); L.gf_stems_close(g); el=time.time()-t0
    print(f,'windows',k,'of',w,'time/length %.2f, network %.0f%%'%(el/(n/SR),100*tn/el))
    tot=0
    for k2 in names:
        e=rd(k2+'.wav'); tot=tot+e; r=src.get(k2)
        print('   %-7s'%k2, 'SDR %.1f dB'%db(r,e) if r is not None else 'level %.1f dBFS'%(20*np.log10(np.sqrt((e**2).mean())+1e-9)))
    print('   sum vs mix %.1f dB'%db(mix,tot))
