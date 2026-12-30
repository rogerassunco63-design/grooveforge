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
trial('78 as now','b.onnx'); trial('39 as now','c.onnx'); trial('78, 2 threads','b.onnx',2); trial('78, 1 thread','b.onnx',1)
trial('78 arena','b.onnx',enable_cpu_mem_arena=True,enable_mem_pattern=True)
o=ort.SessionOptions(); o.intra_op_num_threads=4; o.enable_profiling=True; o.enable_cpu_mem_arena=False
s=ort.InferenceSession('b.onnx',o); N=s.get_inputs()[0].shape[2]; s.run(None,inputs(N,L.gf_stems_columns(N))); p=json.load(open(s.end_profiling()))
c=collections.Counter()
for e in p:
    if e.get('cat')=='Node' and e['name'].endswith('_kernel_time'): c[e['args']['op_name']]+=e['dur']
T=sum(c.values()); print('ops',[(k,'%.1f%%'%(100*v/T)) for k,v in c.most_common(14)],T/1e6)
top=sorted([e for e in p if e.get('cat')=='Node' and e['name'].endswith('_kernel_time')],key=lambda e:-e['dur'])[:14]
for e in top: print('  %.0f ms'%(e['dur']/1e3),e['name'][:70],e['args'].get('input_type_shape'),e['args'].get('output_type_shape'))
for f in ('b','c'):
    o=ort.SessionOptions(); o.graph_optimization_level=ort.GraphOptimizationLevel.ORT_ENABLE_BASIC; o.optimized_model_filepath=f+'32.onnx'; ort.InferenceSession(f+'.onnx',o)
from onnxruntime.quantization import quantize_dynamic,QuantType
quantize_dynamic('b32.onnx','bq.onnx',op_types_to_quantize=['MatMul','Gemm'],weight_type=QuantType.QInt8,per_channel=True); trial('78 int8 transformer','bq.onnx')
try:
    from onnxconverter_common import float16
    for f in ('b','c'):
        m=float16.convert_float_to_float16(onnx.load(f+'32.onnx'),keep_io_types=True,disable_shape_infer=False); onnx.save(m,f+'16.onnx'); trial(f+' half precision',f+'16.onnx')
except Exception as e: print('fp16 failed',str(e)[:500])
