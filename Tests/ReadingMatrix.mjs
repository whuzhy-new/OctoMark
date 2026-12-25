import assert from 'node:assert/strict'
import {reorder} from '../Renderer/ReadingBlocks.js'
import {edit as sourceIndent} from '../Renderer/SourceIndent.js'
import {blockTokens,render,compatible} from '../Renderer/Markdown.js'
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

// Compare both directions at the same visual gap. List ordinals and
// indentation may change, but every piece of content must survive once.
const blocks=[
  '# TITLE','PARA','- A\n- B','8. NUM\n9. ORDER','- [ ] BOX\n- [x] DONE','> QUOTE',
  '- PARENT\n  - CHILD\n  - KID\n- END','~~~js\nCODE\n~~~','| KEY | VAL |\n|---|---|\n| ONE | TWO |',
  '![IMG](pic.png)','$$MATH$$','---'
]
const words=s=>s.match(/[A-Z]+|【.】/g).sort()
let moves=0
for(const block of blocks)for(const prefix of ['- ','1. ','- [x] ']){
  const list=prefix+'【甲】\n'+prefix+'【乙】'
  for(const [source,origin] of [[list+'\n\n'+block,3],[block+'\n\n'+list,0]]){
    const target=source.split('\n').findIndex(row=>row.endsWith('【甲】'))
    const {text}=reorder(source,origin,target,target+1)
    assert.deepEqual(words(text),words(source))
    const pos=text.indexOf(block.match(/[A-Z]+/)?.[0]??'---')
    assert.ok(text.indexOf('【甲】')<pos && pos<text.indexOf('【乙】'),source+' → '+text)
    moves++
  }
}
const topItems=s=>blockTokens(s).filter(t=>t.type==='list_item_open' && t.level===1).map(t=>t.map[0])
for(const source of [
  '- 甲\n- 乙\n- 丙\n- 丁\n- 戊','1. 甲\n2. 乙\n3. 丙\n4. 丁\n5. 戊','- 甲\n- 乙\n  - 子级项\n- 丙\n- 丁\n- 戊'
]){
  const items=topItems(source)
  for(let i=0;i<items.length;i++)for(let j=0;j<=items.length;j++){
    if(j===i || j===i+1)continue
    const {text}=reorder(source,items[i],items[j-1],items[j])
    const expected=source.match(/[甲乙丙丁戊]/g)
    const [moved]=expected.splice(i,1)
    expected.splice(j>i?j-1:j,0,moved)
    assert.deepEqual(text.match(/[甲乙丙丁戊]/g),expected)
    assert.equal(topItems(text).length,items.length)
    if(source.includes('子'))assert.ok(text.includes('乙\n  - 子级项'))
    moves++
  }
}
console.log(moves+' 种列表插入与重排组合通过')

// Check the exact UTF-16 delta the native text view applies to its selection.
for(const [source,selected,expected] of [
  ['1. 甲\n2. 乙\n3. 丙\n4. 丁','乙\n3. 丙','1. 甲\n   1. 乙\n   2. 丙\n2. 丁'],
  ['首行\n第二行\n末行','首行\n第二行\n','    首行\n    第二行\n末行'],
  ['~~~md\n- 示例\n- 代码\n~~~','代码','~~~md\n- 示例\n    - 代码\n~~~'],
  ['- 父\n- 子📎项\n  - [x] 已选','📎','- 父\n  - 子📎项\n    - [x] 已选']
]){
  const at=source.indexOf(selected)
  const apply=(text,e)=>text.slice(0,e.start)+e.value+text.slice(e.end)
  const forward=sourceIndent(source,at,at+selected.length,false)
  assert.equal(apply(source,forward),expected)
  const back=sourceIndent(expected,forward.anchor,forward.head,true)
  assert.equal(apply(expected,back),source)
  assert.deepEqual([back.anchor,back.head],[at,at+selected.length])
}
console.log('源码 Tab 和 Shift+Tab 选区、代码、编号与任务缩进通过')
