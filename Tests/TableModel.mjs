import assert from 'node:assert/strict'
import MarkdownIt from 'markdown-it'
import {tableEnd,tableEdit} from '../Renderer/SourceIndent.js'
import {changeTable,clipboardRows,emptyTable,tableAt} from '../Renderer/Table.js'
import {combine,contains,indices} from '../Renderer/TableAreas.js'

const md=new MarkdownIt()
function parse(s){
  const tokens=[]
  md.block.parse(s,md,{},tokens)
  return tokens
}
const before='前文 🎨\n\n',after='\n\n后文\n'
const header='| 作品 | 作者 | 链接 |'
const rule='| :---- | :-: | ---: |'
const rowA='| **Poem**<br>诗 | 张\\|李 | [查看](https://a.test) |'
const rowB='| `1\\|2` | 🚲 | 乙 |'
const source=before+[header,rule,rowA,rowB].join('\n')+after
const at=source.indexOf('张')
const pos={line:2,row:1,col:1}
const apply=(s,a,v,p=pos)=>changeTable(s,parse,p,a,v)
const edits=['row-above','row-below','row-end','row-duplicate','row-delete','row-up','row-down','row-clear',
  'col-left','col-right','col-end','col-duplicate','col-delete','col-prev','col-next','col-clear','cell-clear',
  'align-default','align-left','align-center','align-right','tab','delete-table']
for(const action of edits){
  const result=apply(source,action)
  assert.ok(result,action)
  const edit=tableEdit(source,at,action)
  assert.equal(source.slice(0,edit.start)+edit.value+source.slice(edit.end),result.text,action)
  assert.equal(result.caret,edit.anchor)
  if(action==='delete-table'){
    assert.equal(result.text,before+'后文\n')
    continue
  }
  assert.ok(result.text.startsWith(before) && result.text.endsWith(after))
  const focused=tableAt(result.text,parse(result.text),result.caret)
  assert.equal(focused.row,result.row,action)
  assert.equal(focused.col,result.col,action)
}
assert.equal(tableEnd(source,at),source.length-after.length)
assert.equal(tableEnd(source,1),null)
assert.equal(tableEnd('```\n'+source+'```',at+4),null)
const columns=apply(source,'col-move',0)
assert.ok(columns.text.includes('| :-: | :---- | ---: |'))
assert.ok(columns.text.includes('| 张\\|李 | **Poem**<br>诗 | [查看](https://a.test) |'))
assert.equal(apply(columns.text,'col-move',1,{...pos,col:0}).text,source)
const rows=apply(source,'row-move',0)
assert.ok(rows.text.startsWith(before+rowA+'\n'+rule+'\n'+header))
assert.equal(apply(rows.text,'row-move',1,{...pos,row:0}).text,source)
const pair=apply(source,'row-move',{rows:2,to:0})
assert.equal(pair.text,before+[rowA,rule,rowB,header].join('\n')+after)
assert.equal(apply(pair.text,'row-move',{rows:2,to:1},{...pos,row:0}).text,source)
const twoCols=apply(source,'col-move',{cols:2,to:0})
assert.ok(twoCols.text.includes('| :-: | ---: | :---- |'))
assert.equal(apply(twoCols.text,'col-move',{cols:2,to:1},{...pos,col:0}).text,source)
assert.equal(apply(source,'row-move',{rows:2,to:2}),null)
assert.equal(apply(source,'col-move',{cols:2,to:-1}),null)
assert.equal(apply(source,'row-delete').text,source.replace(rowA+'\n',''))
assert.equal(apply(source,'align-right').text,source.replace(':-:','---:'))
assert.equal(apply(source,'col-left').text,source.replace(' 作者','  | 作者').replace(' :-:',' --- | :-:')
  .replace(' 张','  | 张').replace(' 🚲','  | 🚲'))
assert.ok(apply(source,'row-duplicate').text.includes(rowA+'\n'+rowA))
assert.ok(apply(source,'col-duplicate').text.includes('| 张\\|李 | 张\\|李 |'))
assert.equal(apply(source,'cell-clear').text,source.replace('张\\|李',''))
assert.equal(apply(source,'delete-table').text,before+'后文\n')
assert.equal(apply(emptyTable(1,1),'delete-table',null,0).text,'')
assert.equal(apply(emptyTable(1,1),'col-delete',null,0),null)
assert.equal(apply(emptyTable(1,1),'row-delete',null,0),null)
for(const [prefix,body] of [['',''],['> ','> '],['> > ','> > '],['- ','  '],['1. ','   '],['> 1. ','>    ']]){
  const old=prefix+'| 姓名 | 地区 |\n'+body+'--- | ---:\n'+body+'| 王 |\n'+body+'| 李 | 京 | 额外内容 |'
  const result=apply(old,'row-delete',null,0)
  assert.equal(result?.text,prefix+'| 王 |  |\n'+body+'--- | ---:\n'+body+'| 李 | 京 | 额外内容 |')
  assert.ok(apply(old,'col-next',null,0).text.includes('额外内容'))
  assert.ok(apply(old,'tab',null,0).text.endsWith(body+'|  |  |'))
  assert.ok(apply(old,'row-move',0,old.indexOf('李')).text.includes('| 李 | 京 | 额外内容 |'))
}
const literal='- 姓名 | 地区\n--- | ---:\n王 | 上海'
assert.ok(apply(literal,'col-next',null,0).text.startsWith('| 地区|- 姓名 |'))
const whitespace='甲|乙\n  ---|---\n丙|丁\n  戊|己'
assert.equal(apply(whitespace,'align-right',null,0).text,'甲|乙\n  |---:|---|\n丙|丁\n  戊|己')
assert.equal(apply('- | 班级 |\n  | --- |','row-duplicate',null,0).text,'- | 班级 |\n  | --- |\n  | 班级 |')
const pasted=apply(source,'paste',[['新','右','多一列'],['下','再下','末'],['又一行']])
assert.equal(clipboardRows('甲\n乙'),null)
assert.equal(clipboardRows('甲\n乙',3),null)
assert.deepEqual(clipboardRows('甲\n乙\n',2),[['甲'],['乙']])
assert.deepEqual(clipboardRows('甲\n乙\n',3),[['甲'],['乙'],['']])
assert.deepEqual(clipboardRows('"甲""乙\n丙"\r\n丁',2),[['甲"乙\n丙'],['丁']])
assert.deepEqual(clipboardRows('甲\t乙\n丙\t丁\n'),[['甲','乙'],['丙','丁']])
assert.ok(pasted.text.includes('| **Poem**<br>诗 | 新 | 右 | 多一列 |'))
assert.ok(pasted.text.includes('| :---- | :-: | ---: | --- |'))
assert.ok(pasted.text.includes('|  | 又一行 |  |  |'))
console.log('✓ 已有表格的行列、正文、对齐、光标、引用、列表和源码模式往返')

// Exhaust all pairs of rectangles in a 4x4 grid. Every cell must be covered
// at most once, including when a cut leaves several disconnected pieces.
const boxes=[]
for(let top=0;top<4;top++)for(let left=0;left<4;left++){
  for(let rows=1;rows<=4-top;rows++)for(let cols=1;cols<=4-left;cols++){
    boxes.push({top,left,rows,cols})
  }
}
for(const a of boxes)for(const b of boxes)for(const remove of [true,false]){
  const areas=combine([a],b,remove),xs=new Set(),ys=new Set()
  for(let r=0;r<4;r++)for(let c=0;c<4;c++){
    const inside=remove?contains(a,r,c) && !contains(b,r,c):contains(a,r,c) || contains(b,r,c)
    assert.equal(areas.filter(p=>contains(p,r,c)).length,Number(inside))
    if(inside){xs.add(c);ys.add(r)}
  }
  assert.deepEqual(indices(areas,'row'),[...ys])
  assert.deepEqual(indices(areas,'col'),[...xs].sort())
}
const split={areas:[{top:0,left:0,rows:1,cols:1},{top:2,left:2,rows:1,cols:1}]}
assert.equal(apply(source,'cell-clear',split).text,source.replace('作品','').replace('乙',''))
assert.equal(apply(source,'col-delete',split).text,before+'| 作者 |\n| :-: |\n| 张\\|李 |\n| 🚲 |'+after)
assert.equal(apply(source,'area-paste',split),null)
assert.equal(apply(source,'area-paste',{...split,data:[['内容']]}).text,source.replace('作品','内容').replace('乙','内容'))
assert.equal(apply(source,'cell-clear',{areas:[{top:2,left:2,rows:1,cols:2}]}),null)
console.log('✓ 20,000 组矩形追加、扣除及跨行列批处理')
