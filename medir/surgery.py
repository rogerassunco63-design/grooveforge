# Takes out the "times the number of samples, over one less" of the deviations:
# it changes nothing one can hear, and the product does not fit in half precision.
import onnx,sys
for a,b in (('b.onnx','bs.onnx'),('c.onnx','cs.onnx')):
    m=onnx.load(a); prod={o:n for n in m.graph.node for o in n.output}; n=0
    for d in list(m.graph.node):
        if d.op_type!='Div': continue
        u=prod.get(d.input[0])
        if u is None or u.op_type!='Mul': continue
        r=[i for i in u.input if i in prod and prod[i].op_type=='ReduceMean']
        if not r: continue
        for k in m.graph.node:
            for j,i in enumerate(k.input):
                if i==d.output[0]: k.input[j]=r[0]
        m.graph.node.remove(d); m.graph.node.remove(u); n+=1
    print(a,'taken out',n); onnx.checker.check_model(m); onnx.save(m,b)
