import sharp from 'sharp'
const dir = '.build/checks/'+process.argv[2]+'/Screens/'
const parts = []
for (const [i,s] of ['tabs','dark','warm'].entries()){
 const file = dir+'20-'+s+'.png'
 const row=await sharp(file).extract({left:0,top:0,width:2720,height:342}).resize(1360).png().toBuffer()
 const {data,info}=await sharp(file).removeAlpha().raw().toBuffer({resolveWithObject:true})
 let ys=[0,6,16,32,42,49,50,51,52,53,54,55,58,60,65,75,83,94,95,96,101]
 console.log(s,ys.map(y=>y+'='+data[(y*2*info.width+1500)*info.channels]).join(' '))
 parts.push({input:row,top:i*181,left:0})
}
await sharp({create:{width:1360,height:533,channels:3,background:'#cacaca'}}).composite(parts).png().toFile('.build/checks/header-'+process.argv[2]+'.png')
