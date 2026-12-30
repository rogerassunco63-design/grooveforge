import sys,time,resource,threading,numpy as np,onnxruntime as ort
def now():
    for l in open('/proc/self/status'):
        if l.startswith('RssAnon'): return int(l.split()[1])//1024
peak=[0]
def watch():
    while True:
        peak[0]=max(peak[0],now()); time.sleep(.005)
threading.Thread(target=watch,daemon=True).start()
m,lvl,ar=sys.argv[1],sys.argv[2],sys.argv[3]=='1'
o=ort.SessionOptions(); o.intra_op_num_threads=4; o.enable_cpu_mem_arena=ar; o.enable_mem_pattern=ar
o.graph_optimization_level={'all':ort.GraphOptimizationLevel.ORT_ENABLE_ALL,'basic':ort.GraphOptimizationLevel.ORT_ENABLE_BASIC,'none':ort.GraphOptimizationLevel.ORT_DISABLE_ALL}[lvl]
t=time.time(); s=ort.InferenceSession(m,o); tl=time.time()-t; pl=peak[0]; al=now(); peak[0]=0
if lvl=='all' and not ar: print([(i.name,i.shape,i.type) for i in s.get_inputs()],[(i.name,i.shape) for i in s.get_outputs()])
f={i.name:np.random.randn(*i.shape).astype(np.float32)*.1 for i in s.get_inputs()}
ts=[]
for _ in range(2):
    t=time.time(); s.run(None,f); ts.append(time.time()-t)
print(m,lvl,'arena' if ar else 'no-arena','load %.1fs peak %d MB, after %d MB; run %.1fs peak %d MB'%(tl,pl,al,ts[-1],peak[0]),flush=True)
