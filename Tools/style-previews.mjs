// Run after npm run build when the article styles change. Render the gallery
// once, offline, so opening it never needs 21 web views or the user's document.
import fs from 'node:fs'
import {pathToFileURL} from 'node:url'
import sharp from 'sharp'
import {engines,options} from '../Tests/Browser.mjs'

const styles=JSON.parse(fs.readFileSync('Resources/ReadingStyles.json'))
const palettes=JSON.parse(fs.readFileSync('Resources/Palette.json'))
const browser=await engines.find(engine=>engine.name==='WebKit').launch()
const width=218,height=124,columns=3
try {
  const page=await browser.newPage({viewport:{width,height},reducedMotion:'reduce',deviceScaleFactor:1.5})
  await page.goto(pathToFileURL('Resources/Reader/index.html').href)
  await page.addStyleTag({content:`
    body {height:100vh;display:grid;align-items:center}
    html {overflow:hidden}
    #paper {width:100%;padding:0 16px;display:flow-root;margin:0}
    #paper > p {margin-block:.44em 0}
    #paper figure.listing {margin:.4em 0 0}
    #paper figcaption {display:none}
    #paper pre {padding:.32em .56em}
  `})
  for(const [paper,colors] of Object.entries(palettes)) {
    const tiles=[]
    for(const [index,{id,group}] of styles.entries()){
      const example=group===styles[0].group ? '```swift\nlet n = 42\n```' : '[笔记](#) · Notes'
      await page.evaluate(async ({settings,example})=>{
        window.paperAPI.load('# Aa 书页\n\n'+example,settings,{line:0,fraction:0,progress:0},1)
        await document.fonts.ready
        const el=document.querySelector('#paper')
        const scale=Math.min(1,(innerHeight-18)/el.offsetHeight)
        el.style.transform='scale('+scale+')'
        el.style.transformOrigin='center top'
        el.style.translate='0 '+((el.offsetHeight*(1-scale))/2)+'px'
      },{example,settings:{...options,typeface:'preset',style:id,colors,dark:paper==='dark',size:19,leading:1.5}})
      const tile=await page.screenshot()
      const {width:w,height:h}=await sharp(tile).metadata()
      tiles.push({input:tile,top:Math.floor(index/columns)*h,left:(index%columns)*w})
    }
    const size=await sharp(tiles[0].input).metadata()
    const create={width:size.width*columns,height:size.height*Math.ceil(styles.length/columns),channels:3,background:colors.bg}
    await sharp({create}).composite(tiles).png({palette:true,colours:192}).toFile('Resources/Styles-'+paper+'.png')
  }
} finally {await browser.close()}
