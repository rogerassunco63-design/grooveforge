
import MNN,MNN.expr as Fx,MNN.nn as nn,numpy as np,resource,sys,time
f,N,mem=sys.argv[1],int(sys.argv[2]),sys.argv[3]; F=(N+1023)//1024; m=lambda: resource.getrusage(resource.RUSAGE_SELF).ru_maxrss//1024
a=m(); rt=nn.create_runtime_manager(({'precision':'low','backend':'CPU','numThread':4,'memory':mem},)); net=nn.load_module_from_file(f,['mix','spec'],['freq','time'],runtime_manager=rt); b=m()
for _ in range(3):
    t=time.time(); o=net.forward([Fx.const(np.random.randn(1,2,N).astype('f4')*.1,[1,2,N],Fx.NCHW),Fx.const(np.random.randn(1,2,2048,F,2).astype('f4')*.01,[1,2,2048,F,2],Fx.NCHW)]); [v.read() for v in o]; print(f,mem,'start',a,'loaded',b,'peak',m(),'MB  %.2f s'%(time.time()-t))
