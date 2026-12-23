// Compare isolated window captures against WebKit snapshots in the same run.
import fs from 'node:fs'
import sharp from 'sharp'
const run=process.argv[2]
if (!run || !/^[a-z0-9_-]+$/i.test(run)) throw Error('请指定测试批次')
const root='.build/checks/'+run
let region
let failed=0, total=0, occluded=0
for(const row of fs.readFileSync(root+'.log','utf8').split('\n')){
  if(row.startsWith('STATUS'))region=row.match(/occluded (\w+).*rect \(([^)]+)\)/)
  if(!row.startsWith('CAPTURE') || !region)continue
  const key=row.split(' ')[2]
  const [x,y,w,h]=region[2].split(', ').map(Number)
  const visible=region[1]==='false'
  region=null
  const base=root+'/Screens/'+key+'.png', web=root+'/Web/'+key+'.png'
  if(!fs.existsSync(base)){failed++;console.error("Missing window capture",key);continue}
  if(!fs.existsSync(web)){failed++;console.error('Missing WebKit snapshot',key);continue}
  const frame=await sharp(base).metadata(), scale=frame.width/Number(row.split(', ').at(-2))
  const bounds={left:Math.round(x*scale)+8,top:frame.height-Math.round((y+h)*scale)+8,width:Math.round(w*scale)-16,height:Math.round(h*scale)-16}
  const spreads=await Promise.all([sharp(base).extract(bounds),sharp(web)].map(async p=>{
    const bytes=await p.resize(200,200,{fit:'fill'}).removeAlpha().greyscale().raw().toBuffer()
    const mean=bytes.reduce((s,v)=>s+v,0)/bytes.length
    return Math.sqrt(bytes.reduce((s,v)=>s+(v-mean)**2,0)/bytes.length)
  }))
  total++
  if(spreads[1]<2||spreads[0]<2 && visible)failed++
  if(spreads[0]<2 && !visible)occluded++
  console.log(key,key.startsWith('test-')?'simulated':'native',visible?'visible':'occluded','window / web',...spreads.map(x=>x.toFixed(2)))
}
console.log({total,occluded,failed})
if(failed||!total)process.exitCode=1
