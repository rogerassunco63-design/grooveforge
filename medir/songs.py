"""Songs whose beats and chords are known, played by a soundfont."""
import mido, subprocess, random, json, os
SF='assets/soundfonts/default.sf2'
Q={'':[0,4,7],'m':[0,3,7],'7':[0,4,7,10],'m7':[0,3,7,10],'maj7':[0,4,7,11],'dim':[0,3,6],'sus4':[0,5,7]}
N=['C','C#','D','D#','E','F','F#','G','G#','A','A#','B']
def song(name,bpm,chords,beats_per=4,bpb=4,style='pop',drums=True,seed=0,loops=1,lead=0.0,voice=True,swing=0):
    """chords: list of (root, quality[, beats])"""
    r=random.Random(seed); ev=[]; truth=[]; b=0.0
    chords=chords*loops
    def note(ch,s,d,k,v): ev.append((max(0,s+r.gauss(0,.008)),1,ch,k,v)); ev.append((s+d,0,ch,k,0))
    for c in chords:
        root,q=c[0],c[1]; L=c[2] if len(c)>2 else beats_per
        truth.append((b,L,N[root%12]+q)); t=[root+i for i in Q[q]]
        base=36+root%12; mid=[(60+x if 60+x<72 else 48+x) if x<12 else 48+x for x in [y%12 for y in t]]
        for i in range(int(L)):
            if style=='pop':
                note(1,b+i,.9,base if i%2==0 else base+(7 if q not in('dim',) else 6),95)
                if i%2==0: [note(0,b+i,1.8,k,75) for k in mid]
                [note(2,b+i+.5,.4,k+12,60) for k in mid[:3]]
            elif style=='ballad':
                if i==0: note(1,b,L-.2,base,90)
                seq=[mid[0],mid[1],mid[2],mid[1]+12 if len(mid)<4 else mid[3]]
                for j in range(2): note(0,b+i+j*.5,1.5,seq[(i*2+j)%4],70)
            elif style=='forro':
                if i%2==0: note(1,b+i,.6,base,100); note(1,b+i+.75,.3,base+7,85)
                [note(3,b+i+.5,.3,k,75) for k in mid]; 
                if i%2==0: [note(3,b+i,.3,k,65) for k in mid]
            if voice and r.random()<.75:
                note(4,b+i,.8,60+r.choice(t+[t[0]+2,t[0]+(9 if q in('','7','maj7') else 10)]),85)
            if drums:
                bar=int(b+i)%bpb
                note(9,b+i,.1,36 if bar in((0,2) if bpb==4 else (0,)) else 38,110)
                note(9,b+i,.1,42,70); note(9,b+i+.5,.1,42,55)
        b+=L
    m=mido.MidiFile(ticks_per_beat=480); t=mido.MidiTrack(); m.tracks.append(t)
    t.append(mido.MetaMessage('set_tempo',tempo=mido.bpm2tempo(bpm)))
    for ch,p in {0:0,1:33,2:27,3:21,4:73}.items(): t.append(mido.Message('program_change',program=p,channel=ch))
    if style=='ballad': t.append(mido.Message('program_change',program=48,channel=2))
    ev.sort(key=lambda e:(e[0],e[1])); last=0; off=lead*bpm/60
    for s,on,ch,k,v in ev:
        s+=off; t.append(mido.Message('note_on' if on else 'note_off',note=k,velocity=v,channel=ch,time=max(0,int(round((s-last)*480))))); last=max(last,s)
    m.save('songs/'+name+'.mid')
    subprocess.run(['fluidsynth','-ni','-g','0.5','-r','48000','-F','songs/'+name+'.wav',SF,'songs/'+name+'.mid'],check=True,capture_output=True)
    sp=60/bpm
    json.dump(dict(bpm=bpm,bpb=bpb,lead=lead,chords=[(lead+a*sp,l*sp,c) for a,l,c in truth],beats=[lead+i*sp for i in range(int(b))]),open('songs/'+name+'.json','w'))
SONGS={
 'pop_c':dict(bpm=100,chords=[(0,''),(7,''),(9,'m'),(5,'')],loops=6),
 'pop_a':dict(bpm=128,chords=[(9,'m'),(5,''),(0,''),(7,'')],loops=7,lead=1.3,seed=2),
 'ballad_e':dict(bpm=68,chords=[(4,''),(11,''),(1,'m'),(9,''),(4,''),(11,''),(9,''),(9,'')],loops=2,style='ballad',drums=False,seed=3),
 'gospel':dict(bpm=76,chords=[(2,'maj7'),(11,'m7'),(4,'m7'),(9,'7'),(7,''),(6,'m'),(4,'m',2),(9,'7',2),(2,'')],loops=2,style='ballad',seed=4),
 'forro':dict(bpm=112,chords=[(7,'m',2),(0,'m',2),(2,'7',2),(7,'m',2)],loops=12,bpb=2,style='forro',seed=5),
 'waltz':dict(bpm=96,chords=[(5,'',3),(0,'7',3),(5,'',3),(10,'',3),(5,'',3),(0,'',3),(5,'',6)],loops=4,bpb=3,seed=6),
 'fast':dict(bpm=150,chords=[(4,'m'),(0,''),(7,''),(2,''),(4,'m'),(0,''),(2,'sus4'),(2,'')],loops=4,seed=7),
 'slow_half':dict(bpm=84,chords=[(10,'',2),(5,'',2),(7,'m',2),(3,'',2)],loops=9,seed=8,lead=.6),
}
if __name__=='__main__':
    for k,v in SONGS.items(): song(k,**v); print(k,os.path.getsize('songs/'+k+'.wav')//192000,'s')
