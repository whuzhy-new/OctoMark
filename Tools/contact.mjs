import sharp from 'sharp';import fs from 'node:fs';
const [which,targets,s,c,output]=process.argv.slice(2), w=Number(s),col=Number(c)
const base='.build/checks/'+which+'/Screens/'
const files=fs.readdirSync(base)
const ids=targets.split(',')
let items=[]
let y=0
for(let i=0;i<ids.length;i+=col){
 let h=0
 for(let j=0;j<col && j+i<ids.length;j++){
  const n=ids[i+j]
  const f=files.find(f=>f.startsWith(n)&&!f.includes('sheet'))||files.find(f=>f.startsWith(n))
  if(!f)continue
  const {data,info}=await sharp(base+f).resize(w-6).png().toBuffer({resolveWithObject:true})
  items.push({input:data,top:y,left:j*w});h=Math.max(h,info.height)
 }
 y+=h+8
}
await sharp({create:{width:w*col,height:y,channels:3,background:'#a7a7a7'}}).composite(items).jpeg({quality:93}).toFile(output)
