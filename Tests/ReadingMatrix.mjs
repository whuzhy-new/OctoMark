import assert from 'node:assert/strict'
import {render,compatible} from '../Renderer/Markdown.js'
import {plain,tags,toggled,encode,inserted,serialize} from '../Renderer/ReadingModel.js'

const sources=['**A**','**A**乙','甲**A**','甲**A**乙','__A__','***A***','**甲****乙**','**A** **B**','**A**，**B**','*A*','**A**B**C**','**A** *B*','==A==','~~A~~','**A*B*C**']
const inputs=['Z','中','。','，','👍','😄','👩‍💻','*','**','!','， ','。啊','＿','  ，','[','\u00a0a','-','+','1. ','#',' ',' ⌘']
function parse(text){
  const segments=[]
  render(text,{segments})
  return segments
}
let count=0
for(const source of sources){
  const [run]=parse(source)
  const chars=run.chars
  for(let i=0;i<=chars.length;i++)for(const input of inputs){
    const marks=chars[Math.max(0,i-1)].marks
    const next=chars.slice(0,i).concat(inserted(input,marks),chars.slice(i))
    const {raw}=serialize(next)
    assert.ok(compatible(raw,next),JSON.stringify({source,i,input,raw}))
    const actual=parse(raw).map(r=>plain(r.chars)).join('')
    // Markdown ignores ASCII indentation and trailing line spaces.
    assert.equal(actual,plain(next).replace(/^ +| +$/g,''),JSON.stringify({source,i,input,raw,actual}))
    count++
  }
}
console.log('通过 '+count+' 种插入位置与字符组合的重新排版检查')

const combinations=['**ABC**','**A**乙','甲**A**','甲**A**乙','__AB__','***ABC***','**甲****乙**','**A** **B**','**A**，**B**','*AB*','**A**B**C**','**A** *B*','==AB==','~~AB~~','**A*B*C**','*A***B**','*A*B*C*']
let accepted=0,declined=0
for(const source of combinations){
  const [{chars}]=parse(source)
  for(let a=0;a<chars.length;a++)for(let b=a+1;b<=chars.length;b++)for(const m of ['**','*','~~','==']){
    const on=!chars[a].marks.some(x=>tags[x]===tags[m])
    const edited=chars.map((c,i)=>i<a||i>=b?c:{...c,marks:toggled(c.marks,m,on)})
    const encoded=encode(edited,compatible)
    if(!encoded){declined++;continue}
    const {raw}=encoded
    const actual=parse(raw).flatMap(r=>r.chars)
    assert.equal(plain(actual),plain(chars),JSON.stringify({source,a,b,m,raw}))
    for(const [i,c] of actual.entries()){
      if(!/[\p{L}\p{N}]/u.test(c.ch))continue
      const styles=ms=>ms.map(x=>tags[x]).sort()
      assert.deepEqual(styles(c.marks),styles(edited[i].marks))
    }
    accepted++
  }
}
assert.equal(accepted,294)
assert.equal(declined,18)
console.log('混合样式检查通过，其中 '+accepted+' 种正常应用，'+declined+' 种受保护')
