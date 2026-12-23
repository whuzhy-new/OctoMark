// macOS may return the entire parent window for a sheet. Extract its exact frame.
import sharp from 'sharp'
import fs from 'node:fs'
const key=process.argv[2]
if(!/^[A-Za-z0-9_-]+$/.test(key??''))throw Error("请提供设置截图批次")
const base='.build/checks/'+key
const log=fs.readFileSync(base+'.log','utf8')
const size=name=>log.split('\n').find(x=>x.startsWith('CAPTURE') && x.split(' ')[2]===name).split('(')[1].split(')')[0].split(', ').map(Number)
const [x,y,w,h]=size('01-read'), images=[]
for(let i=0;i<4;i++){
  const name='settings-'+i
  const [sx,sy,sw,sh]=size(name)
  const input=sharp(base+'/Screens/'+name+'.png'), {width,height}=await input.metadata()
  const scale=width/w
  const pad=12
  if(width/height>w/h-0.1)input.extract({left:Math.round((sx-x-pad)*scale),top:Math.round((y+h-sy-sh-pad)*scale),width:Math.round((sw+2*pad)*scale),height:Math.round((sh+2*pad)*scale)})
  const data=await input.resize(536,546,{fit:'contain',background:'#ccc'}).png().toBuffer()
  images.push({input:data,top:Math.floor(i/2)*546,left:i%2*536})
}
await sharp({create:{width:1072,height:1092,channels:3,background:'#cccccc'}}).composite(images).png().toFile(base+'/settings.png')
