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
def sess(f,t=4,none=False,**k):
    o=ort.SessionOptions(); o.intra_op_num_threads=t; o.enable_cpu_mem_arena=False; o.enable_mem_pattern=False
    if none: o.graph_optimization_level=ort.GraphOptimizationLevel.ORT_DISABLE_ALL
    for a,b in k.items(): setattr(o,a,b)
    return ort.InferenceSession(f,o)

import json,collections,onnx,os,sys
def db(a,b): return 10*np.log10((a**2).sum()/((a-b)**2).sum()+1e-12)
def inputs(N,F):
    outs=(C.c_char_p*6)(*[(k+'.wav').encode() for k in names]); g=L.gf_stems_open(b'mix.wav',outs,N)
    a=np.zeros((1,2,N),'f4'); sp=np.zeros((1,2,2048,F,2),'f4'); L.gf_stems_next(g,a.ctypes.data,sp.ctypes.data); L.gf_stems_close(g); return {'mix':a,'spec':sp}
print('ORT',ort.__version__,[x for x in open('/proc/cpuinfo') if 'Features' in x][0].strip()[:300])
REF={}
def trial(name,f,t=4,**k):
    try:
        s=sess(f,t,**k); N=s.get_inputs()[0].shape[2]; F=L.gf_stems_columns(N); x=inputs(N,F); ts=[]
        for _ in range(3): q=time.time(); r=s.run(['freq','time'],x); ts.append(time.time()-q)
        R=REF.setdefault(N,r); print('%-34s %5.2f s a window, %.3f of the length, vs ref freq %.0f time %.0f dB'%(name,min(ts),min(ts)/(N/SR),db(R[0],r[0]),db(R[1],r[1])),flush=True); return s
    except Exception as e: print(name,'FAILED',str(e)[:300],flush=True)

import MNN,MNN.expr as Fx,MNN.nn as nn,onnx,subprocess
m=onnx.load('c.onnx'); inf=onnx.shape_inference.infer_shapes(m); ty={v.name:v for v in inf.graph.value_info}
print(collections.Counter(n.op_type for n in m.graph.node))
cand=[o for n in m.graph.node for o in n.output if o in ty and ty[o].type.tensor_type.elem_type==1 and n.op_type not in('Cast','Constant')]
print(len(cand))
def check(sel):
    k=onnx.load('c.onnx'); k.graph.output.extend([ty[o] for o in sel]); onnx.save(k,'d.onnx')
    subprocess.run('mnnconvert -f ONNX --modelFile d.onnx --MNNModel d.mnn --bizCode MNN',shell=True,capture_output=True)
    se=ort.InferenceSession('d.onnx'); N=se.get_inputs()[0].shape[2]; F=L.gf_stems_columns(N); x=inputs(N,F); R=se.run(sel,x)
    rt=nn.create_runtime_manager(({'precision':'high','backend':'CPU','numThread':4},)); net=nn.load_module_from_file('d.mnn',['mix','spec'],list(sel),runtime_manager=rt)
    o=net.forward([Fx.const(x['mix'],[1,2,N],Fx.NCHW),Fx.const(x['spec'],[1,2,2048,F,2],Fx.NCHW)]); res=[]
    for nme,r,v in zip(sel,R,o):
        a=np.array(Fx.convert(v,Fx.NCHW).read()).reshape(-1); res.append(db(r.reshape(-1).astype('f8'),a.astype('f8')) if a.size==r.size else -999)
    return res
prod={o:n for n in m.graph.node for o in n.output}

print('final nodes'); 
for n in m.graph.node[-45:]: print('  ',n.op_type,list(n.input),list(n.output),[[x.dim_value for x in ty[i].type.tensor_type.shape.dim] for i in list(n.output) if i in ty])
r=check(cand[-40:]); 
for c0,v in zip(cand[-40:],r): print('  %-12s %-40s %6.1f dB'%(prod[c0].op_type,c0[:40],v))
# the outputs themselves
subprocess.run('mnnconvert -f ONNX --modelFile c.onnx --MNNModel e.mnn --bizCode MNN',shell=True,capture_output=True)
se=ort.InferenceSession('c.onnx'); N=se.get_inputs()[0].shape[2]; F=L.gf_stems_columns(N); x=inputs(N,F); R=se.run(['freq','time'],x)
for shape in (None,'static'):
  for prec in ('high','low'):
    cfg=({'precision':prec,'backend':'CPU','numThread':4},); rt=nn.create_runtime_manager(cfg); net=nn.load_module_from_file('e.mnn',['mix','spec'],['freq','time'],runtime_manager=rt,**({'shape_mutable':False} if shape else {}))
    o=net.forward([Fx.const(x['mix'],[1,2,N],Fx.NCHW),Fx.const(x['spec'],[1,2,2048,F,2],Fx.NCHW)])
    for nme,r,v in zip(('freq','time'),R,o):
        print(shape,prec,nme,v.shape,r.shape,v.data_format); a=np.array(Fx.convert(v,Fx.NCHW).read()).reshape(r.shape); print('   whole %.1f dB'%db(r,a),['%.1f'%db(r[0,i],a[0,i]) for i in range(6)], 'std',r.std(),a.std())
        for perm in range(6): print('     mine',perm,['%.0f'%db(r[0,perm],a[0,q]) for q in range(6)])
