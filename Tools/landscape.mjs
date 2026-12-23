import sharp from 'sharp'
let seed=913777
const rnd=()=>((seed=seed*16807%2147483647)/2147483647)
const art=[]
const push=s=>art.push(s)
const path=(d,fill,o=1)=>push(`<path d="${d}" opacity="${o}" fill="${fill}"/>`)
const line=(d,stroke,w,o=1)=>push(`<path d="${d}" fill="none" stroke="${stroke}" stroke-linecap="round" opacity="${o}" stroke-width="${w}"/>`)
const W=1800,H=420
push(`<svg xmlns="http://www.w3.org/2000/svg" width="1800" height="420"><defs>
<linearGradient id="sky" x1="0" y1="0" x2=".1" y2="1"><stop stop-color="#ecdfce"/><stop offset=".6" stop-color="#fff4df"/><stop offset="1" stop-color="#e8d8be"/></linearGradient>
<linearGradient id="sun" x1="0" y1="0" x2="0" y2="1"><stop stop-color="#cb4128"/><stop offset="1" stop-color="#ec8255"/></linearGradient>
<linearGradient id="lake" x1="0" y1="0" x2="0" y2="1"><stop stop-color="#fbeedb"/><stop offset="1" stop-color="#cfc2ad"/></linearGradient>
</defs><rect width="1800" height="420" fill="url(#sky)"/>
<circle cx="1186" cy="147" r="87" fill="url(#sun)"/>`)
for(let j=0;j<85;j++){
 const y=30+rnd()*220,x=rnd()*W
 path(`M${x} ${y}q${60+rnd()*190} ${-7*rnd()} ${180+rnd()*490} ${rnd()*3}l-290 1Z`,'#fff8ef',.12+rnd()*.33)
}
function fractal(points,amount=0.08){
 let seq=[]
 function sub(a,b){
   const [x,y]=a,[u,v]=b,dx=u-x
   if(dx<2){seq.push(b);return}
   const middle=[(u+x)/2,(v+y)/2+(rnd()-.5)*amount*Math.pow(dx,.78)*2.5]
   sub(a,middle);sub(middle,b)
 }
 seq.push(points[0])
 for(let i=1;i<points.length;i++)sub(points[i-1],points[i])
 return seq
}
const hill=(points,fill,bottom=315,amp=.13,o=1)=>{
 const p=fractal(points,amp)
 path('M'+p.map(([x,y])=>x.toFixed(1)+','+y.toFixed(1)).join('L')+'L'+p.at(-1)[0]+' '+bottom+'H'+points[0][0]+'Z',fill,o)
 return p
}
hill([[0,164],[164,112],[290,140],[410,128],[680,210],[781,171],[951,220],[1100,223],[1265,184],[1298,186],[1493,122],[1560,133],[1663,90],[1800,114]],'#dbccbb',297,.21)
hill([[0,199],[166,222],[330,136],[445,73],[487,54],[514,59],[533,53],[561,61],[680,124],[798,176],[948,220],[1096,249],[1176,247],[1385,201],[1554,124],[1750,171],[1800,183]],'#bcb2a4',304,.09)
path('M302 151L487 54L516 60L536 53L562 60L797 176L655 121L671 137L606 102L594 112L570 94L576 113L538 80L522 96L491 92L438 123L453 98L404 125L433 101Z','#f7ebda',.93)
for(let i=0;i<28;i++){
 const x=410+rnd()*235,y=86+Math.abs(x-520)*.47+rnd()*19
 path(`M${x} ${y}l${(x-520)*.64} ${rnd()*36+28}l${-(x-520)*.52} -28Z`,'#eee3d0',.38)
}
hill([[0,89],[80,112],[192,190],[288,182],[408,220],[559,187],[664,227],[805,236],[912,265],[1049,266],[1456,240],[1550,181],[1650,127],[1800,101]],'#a19889',295,.19)
for(let i=0;i<62;i++){
 const x=rnd()*1780,y=155+Math.sqrt(rnd())*117
 path(`M${x} ${y}q150 ${-9*rnd()} ${450*rnd()+65} 0Z`,'#fff3dd',rnd()*.58)
}
hill([[0,139],[140,159],[271,221],[435,260],[620,278],[855,292],[1102,289],[1332,262],[1498,221],[1667,194],[1800,142]],'#847f73',302,.16)
const pine=(x,y,h,ink)=>{
 const top=y-h
 path(`M${x-h*.019},${y+h*.05}L${x},${top}L${x+h*.02},${y+h*.05}Z`,ink)
 for(let j=0;j<12;j++){
 const f=(j+1)/13,a=y-h+h*f,r=(.02+f*.19)*h*(.5+rnd()*.7)
 path(`M${x},${a-h*.125}l${r} ${h*.2}l${-r*.59} ${-h*.021}l${r*.34} ${h*.037}L${x} ${a+.045*h}l${-r*1.1} ${h*.045}l${r*.42} ${-h*.051}l${-r*.55} ${.025*h}Z`,ink)
 }
}
const forest=(arr,fill,end,h)=>{
 let p=hill(arr,fill,end,.2)
 for(let j=0;j<p.length;j+=1+Math.floor(rnd()*2)){
  let [x,y]=p[j];pine(x,y+3,h*(.15+rnd()*.82)*(.58+.47*Math.sin(j*.058)**2),fill)
 }
}
forest([[0,162],[136,211],[243,237],[380,272],[479,284],[734,300]],'#5d5d53',307,35)
forest([[1104,302],[1231,289],[1343,273],[1445,258],[1546,213],[1668,188],[1800,153]],'#666257',310,52)
push('<rect y="303" width="1800" height="125" fill="url(#lake)"/>')
for(let i=0;i<660;i++){
 const x=rnd()*W,y=303+rnd()*118,w=rnd()*112+5
 path(`M${x} ${y}l${w} .4l${-w*.66} ${.5+rnd()*1.6}Z`,(i%3==0?'#6e6858':'#fffcf0'),.09+rnd()*.5)
}
for(let i=0;i<90;i++){
 const y=303+rnd()*118,x=1186+(rnd()-.5)*(46+(y-290)*1.5)
 line(`M${x} ${y}h${3+rnd()*35}`,'#ec8050',rnd()*2,.25)
}
forest([[0,228],[121,255],[248,303],[364,312],[517,326],[628,336]],'#454943',337,62)
forest([[1206,334],[1343,317],[1445,293],[1570,279],[1629,230],[1708,212],[1800,190]],'#393d39',335,84)
forest([[0,307],[100,325],[188,353],[305,380],[495,406],[803,428]],'#252a28',432,112)
forest([[1241,426],[1405,395],[1510,369],[1630,320],[1757,293],[1800,246]],'#222725',427,121)
for(const [x,y,h] of [[20,342,263],[91,349,187],[143,352,120],[187,368,160],[278,396,117],[1777,322,336],[1681,337,229],[1717,327,168],[1600,370,152],[1555,395,104],[1468,408,87]])pine(x,y,h,'#242a27')
for(const [x,y,w] of [[824,103,32],[878,89,22],[922,113,17],[963,93,15],[860,132,12],[954,144,17],[1011,105,10]]){
 path(`M${x-w} ${y-w*.3}Q${x-w*.35} ${y-w*.39} ${x} ${y}Q${x+w*.28} ${y-w*.72} ${x+w} ${y-w*.7}Q${x+w*.38} ${y-w*.53} ${x} ${y+w*.22}Q${x-w*.4} ${y-w*.24} ${x-w} ${y-w*.3}Z`,'#393731')
}
path('M915 351Q978 360 1023 347L1006 361L938 362Z','#262b29')
line('M967 289L970 353','#41372d',2)
path('M963 294Q918 319 934 348L965 341Z','#ae3626')
path('M973 301L976 343L1008 346Q982 322 973 301','#fff8e9')
line('M932 366H1026M945 371H1003M920 373H957','#615749',1.5,.47)
push('</svg>')
const pixel=await sharp(Buffer.from(art.join(''))).removeAlpha().raw().toBuffer()
for(let i=0;i<pixel.length;i+=3){
 const noise=(rnd()+rnd()+rnd()-1.5)*13
 for(let k=0;k<3;k++)pixel[i+k]=Math.min(255,Math.max(0,pixel[i+k]+noise))
}
const output='Resources/Examples/入门指南/assets/dawn.png'
await sharp(pixel,{raw:{width:W,height:H,channels:3}}).png({palette:true,colours:224}).toFile(output)
