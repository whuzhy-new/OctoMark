import fs from 'node:fs';
import path from 'node:path';
import {build} from 'esbuild';

const out='Resources/Reader';
fs.mkdirSync(out,{recursive:true});
const info = await build({entryPoints:['Renderer/Document.js'],bundle:true,minify:true,
  target:['safari18'],outfile:out+'/document.js',legalComments:'none',metafile:true,
  define:{'process.env.NODE_ENV':'"production"'}});
await build({entryPoints:['Renderer/SourceIndent.js'],bundle:true,minify:true,
  target:['safari18'],format:'iife',globalName:'OctoIndent',outfile:out+'/indent.js',legalComments:'none'});
const math = fs.readFileSync('node_modules/katex/dist/katex.min.css','utf8')
  .replaceAll(/src:url\((fonts\/[^)]+\.woff2)\)[^;}]+/g,(_,f)=>'src:url(data:font/woff2;base64,' + fs.readFileSync(path.join('node_modules/katex/dist',f)).toString('base64') + ') format("woff2")')
  .replace(/\/\*# sourceMappingURL=[^*]+\*\//g,'');
if(math.includes('url(fonts/')) throw Error('Found unbundled font');
const palette=JSON.parse(fs.readFileSync('Resources/Palette.json','utf8')).light
const defaults=Object.entries(palette).map(([name,value])=>'--'+name+':'+value+';').join('')
const styles=fs.readFileSync('Renderer/Styles.css','utf8')
const css=fs.readFileSync('Renderer/Document.css','utf8')
  .replaceAll('/* OCTOMARK_PALETTE */',defaults).replace('/* OCTOMARK_STYLES */',styles)
fs.writeFileSync(out+'/document.css',math+'\n'+css);
fs.copyFileSync('Renderer/Document.html',out+'/index.html');
const deps=[...new Set(Object.keys(info.metafile.inputs).filter(x=>x.startsWith('node_modules/')).map(x=>x.split('node_modules/').pop().split('/')[0]))];
const notices=deps.sort().map(name=>{
  const dir='node_modules/'+name;
  const pkg=JSON.parse(fs.readFileSync(dir+'/package.json'));
  const filename=fs.readdirSync(dir).find(f=>/^(license|licence|copying)(\..*)?$/i.test(f));
  return [name+' '+pkg.version+'  '+pkg.license,filename?fs.readFileSync(dir+'/'+filename,'utf8'):pkg.homepage].join('\n\n')
})
fs.writeFileSync('Resources/Licenses.txt',notices.join('\n\n————————————————————————————————————————\n\n'));
console.log('Bundled '+deps.length+' dependencies, renderer and fonts for offline use.')
