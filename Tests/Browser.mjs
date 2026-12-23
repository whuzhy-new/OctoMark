import {existsSync} from 'node:fs'
if (!process.env.PLAYWRIGHT_BROWSERS_PATH && existsSync('.build/Browsers')) process.env.PLAYWRIGHT_BROWSERS_PATH=process.cwd()+'/.build/Browsers'
const {webkit,chromium}=await import('playwright')
import fs from 'node:fs'
import path from 'node:path'
import os from 'node:os'
const cache=path.join(os.homedir(),'Library/Caches/ms-playwright')
const executable=(key,sub)=>fs.existsSync(cache)?fs.readdirSync(cache).filter(v=>v.startsWith(key+'-')).sort().map(v=>path.join(cache,v,sub)).filter(v=>fs.existsSync(v)).at(-1):undefined
export const options={colors:{primary:'#b53724',ink:'#251815',bg:'#ffffff',border:'#e9e5e4',surface:'#fcfaf9'},size:17,leading:1.85,measure:760,compact:false,dark:false,remote:false,typeface:'system',breaks:false}

export const engines=[
  {name:'Chromium',launch:()=>chromium.launch({headless:true,executablePath:executable('chromium_headless_shell','chrome-headless-shell-mac-arm64/chrome-headless-shell')})},
  {name:'WebKit',launch:()=>webkit.launch({headless:true})}
]
