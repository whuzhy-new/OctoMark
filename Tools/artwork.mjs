import sharp from 'sharp'
import fs from 'node:fs'
import {execFileSync} from 'node:child_process'
const mark=fs.readFileSync('Brand/octomark/kit/B/logo/master-symbol.svg','utf8').match(/ d="([^"]+)"/)[1]
const tile=`<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
<defs><linearGradient id="body" x1="0" y1="0" x2=".22" y2="1"><stop stop-color="#ec684e"/><stop offset=".5" stop-color="#c73c27"/><stop offset="1" stop-color="#a7291a"/></linearGradient>
<linearGradient id="paper" x1="0" x2=".9" y1="0" y2=".3"><stop stop-color="#fffbf7"/><stop offset=".42" stop-color="#ffe5d5"/><stop offset=".62" stop-color="#fff9f6"/><stop offset="1" stop-color="#fffdfb"/></linearGradient>
<linearGradient id="rim" x1=".5" x2=".5" y1="0" y2="1"><stop stop-color="#fff9eb" stop-opacity=".74"/><stop offset=".32" stop-color="white" stop-opacity=".16"/><stop offset="1" stop-color="#75200d" stop-opacity=".25"/></linearGradient>
<filter id="shade" width="150%" height="160%" x="-25%" y="-25%"><feGaussianBlur stdDeviation="14"/></filter>
</defs>
<rect x="100" y="116" width="824" height="824" rx="184" fill="#260d08" opacity=".26" filter="url(#shade)"/>
<rect x="100" y="100" width="824" height="824" rx="184" fill="url(#body)" stroke="url(#rim)" stroke-width="9"/>
<g transform="translate(211 197) scale(6.02)">
<path fill="#680c06" opacity=".36" d="${mark}" transform="translate(0 2)"/>
<path fill="url(#paper)" d="${mark}"/>
</g></svg>`
fs.writeFileSync('Brand/AppIcon.svg',tile)
const folder='.build/AppIcon.iconset'
fs.mkdirSync(folder,{recursive:true})
for(const size of [16,32,128,256,512]) for(const scale of [1,2]){
 await sharp(Buffer.from(tile)).resize(size*scale).png().toFile(folder+'/icon_'+size+'x'+size+(scale===2?'@2x':'')+'.png')
}
execFileSync('/usr/bin/iconutil',['-c','icns',folder,'-o','Resources/OctoMark.icns'])
