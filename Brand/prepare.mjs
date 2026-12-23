import fs from 'node:fs'
const root='Brand/octomark/sets/B/'
const palette=JSON.parse(fs.readFileSync(root+'palette.json'))
const {light,dark}=palette.modes
const colors=m=>({...m,marker:'#f0be45',bg:m.background,panel:m.surfaceAlt,ink:m.text,muted:m.textMuted,link:m.primary})
const ink=palette.brand[1].hex
const brand=palette.brand[0].hex
const out={light:{...colors(light),ink},warm:{...colors(light),bg:'#fbf6ea',surface:'#f7efdf',panel:'#f0e6d4',border:'#e3d7c3',ink:'#3b3027',muted:'#68594c'},dark:{...colors(dark),bg:'#201e1e',ink:'#f5f2f2',panel:'#353132',surface:'#292627',border:'#494344',muted:'#bcb2af'}}
fs.writeFileSync('Resources/Palette.json',JSON.stringify(out,null,2)+'\n')
for(const [name,m] of Object.entries(out)){
  function L(hex){return hex.slice(1).match(/../g).map((v,i)=>{const x=parseInt(v,16)/255;return (x<0.04045? x/12.92:((x+.055)/1.055)**2.4)*[.2126,.7152,.0722][i]}).reduce((a,b)=>a+b)}
  for(const k of ['ink','muted','primary','success','danger','warning','info']) {
    const a=L(m[k]), b=L(m.bg), r=(Math.max(a,b)+.05)/(Math.min(a,b)+.05)
    console.log(name,k,r.toFixed(2))
    if(r<4.5)process.exitCode=1
  }
}
for(const [key,source] of [['Wordmark','full-color'],['WordmarkDark','full-color-dark']]){
  fs.copyFileSync('Brand/octomark/kit/B/logo/'+source+'.png','Resources/'+key+'.png')
}
fs.writeFileSync('Brand/selected.json',JSON.stringify({set:'B',name:'折页',primary:brand,ink,display:"Lora",document:'系统字体、宋体或等宽',source:'octomark/kit/B'},null,2)+'\n')
