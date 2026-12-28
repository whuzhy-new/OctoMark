import {readingIcon} from './ReadingIcons.js'

const actions={
  'row-above':['在上方插入行','rowInsert'],
  'row-below':['在下方插入行','rowInsert',180],
  'col-left':['在左侧插入列','colInsert'],
  'col-right':['在右侧插入列','colInsert',180],
  'row-duplicate':['创建行副本','duplicate'],
  'col-duplicate':['创建列副本','duplicate'],
  'row-up':['上移一行','move'],
  'row-down':['下移一行','move',180],
  'col-prev':['左移一列','move',-90],
  'col-next':['右移一列','move',90],
  'cell-clear':['清空单元格','clear'],
  'cell-copy':['复制单元格','duplicate'],
  'col-clear':['清空列','clear'],
  'row-clear':['清空行','clear'],
  'row-delete':['删除行','removeRow'],
  'col-delete':['删除列','removeCol'],
  'delete-table':['删除表格','trash']
}
const groups={
  range:[['cell-copy','cell-clear'],['row-above','row-below','col-left','col-right'],['row-delete','col-delete','delete-table']],
  row:[['row-above','row-below'],['row-duplicate','row-up','row-down'],['row-clear','row-delete']],
  col:[['col-left','col-right'],['col-duplicate','col-prev','col-next'],['col-clear','col-delete']],
  cell:[['row-above','row-below','col-left','col-right'],['row-duplicate','col-duplicate'],
    ['cell-clear','row-delete','col-delete'],['delete-table']]
}

// Menus stay outside the document so selecting an action never moves the
// text selection or inserts controls in the copied / exported Markdown.
export function tableMenu(perform,highlight){
  const popup=document.createElement('div')
  popup.className='reading-tools table-menu'
  popup.setAttribute('role','menu')
  popup.onmousedown=e=>e.preventDefault()
  let index=-1,items=[],kind
  function mark(i){
    items[index]?.classList.remove('current')
    index=i
    const button=items[i]
    if(!button)return
    button.classList.add('current')
    button.scrollIntoView({block:'nearest'})
    const action=button.dataset.action
    highlight(action.startsWith('row-')?'row':/^(col|align)-/.test(action)?'col':action==='delete-table'?'table':kind)
  }
  function control(action,label){
    const button=document.createElement('button')
    button.type='button'
    button.tabIndex=-1
    button.dataset.action=action
    button.setAttribute('role','menuitem')
    button.setAttribute('aria-label',label)
    button.onpointermove=()=>{if(!button.disabled && items[index]!==button)mark(items.indexOf(button))}
    button.onclick=()=>perform(action)
    return button
  }
  function alignment(cell,cols,columns){
    const group=document.createElement('div')
    group.className='column-align'
    group.setAttribute('role','group')
    group.setAttribute('aria-label','列对齐')
    const align=c=>c.style.textAlign || c.getAttribute('align') || 'default'
    const active=Array.from({length:cols},(_,i)=>cell.parentElement.cells[columns?.[i]??cell.cellIndex+i])
      .every(c=>align(c)===align(cell))?align(cell):null
    for(const [key,title] of [['default','默认'],['left','左对齐'],['center','居中对齐'],['right','右对齐']]){
      const b=control('align-'+key,title)
      b.title=title
      b.setAttribute('role','menuitemradio')
      b.setAttribute('aria-checked',String(active===key))
      b.append(key==='default'?title:readingIcon('align-'+key))
      group.append(b)
    }
    popup.append(group)
  }
  function open(cell,axis,point,keyboard=false,{rows=1,cols=1,columns}={}){
    close()
    kind=axis
    const table=cell.closest('table'),row=cell.parentElement.rowIndex,col=cell.cellIndex
    const height=table.rows.length,width=table.rows[0].cells.length
    const disabled={'row-up':row===0,'row-down':row===height-1,'col-prev':col===0,'col-next':col===width-1}
    const labels={row:'第 '+(row+1)+' 行',col:'第 '+(col+1)+' 列',cell:'编辑表格',range:rows+' 行 × '+cols+' 列'}
    popup.setAttribute('aria-label',labels[axis])
    if(axis!=='row')alignment(cell,cols,columns)
    for(const group of groups[axis]){
      const section=document.createElement('div')
      for(const action of group){
        const [name,icon,rotation]=actions[action]
        if(axis==='range' && action==='delete-table' && (columns || height!==rows || width!==cols))continue
        if((action==='row-delete' && height===rows) || (action==='col-delete' && width===cols))continue
        const title=axis==='range' && /^(row|col)-/.test(action)?
          name.replace(/[行列]$/,word=>' '+(word==='行'?rows:cols)+' '+word):name
        const b=control(action,title)
        b.disabled=!!disabled[action]
        const symbol=readingIcon(icon)
        if(rotation)symbol.style.transform='rotate('+rotation+'deg)'
        b.append(symbol,title)
        section.append(b)
      }
      if(section.childNodes.length)popup.append(section)
    }
    document.body.append(popup)
    popup.scrollTop=0
    items=[...popup.querySelectorAll('button:enabled')]
    // Keep the highlighted axis visible if one side has room.
    const rect=cell.getBoundingClientRect(),w=popup.offsetWidth,h=popup.offsetHeight
    let {x,y}=point
    if(axis==='col'){
      if(rect.right+w+12<=innerWidth)x=rect.right+6
      else if(rect.left>=w+12)x=rect.left-w-6
    }
    if(axis==='row'){
      if(rect.bottom+h+12<=innerHeight)y=rect.bottom+6
      else if(rect.top>=h+12)y=rect.top-h-6
    }
    popup.style.left=Math.max(6,Math.min(innerWidth-w-6,x))+'px'
    popup.style.top=Math.max(6,Math.min(innerHeight-h-6,y))+'px'
    highlight(axis)
    if(keyboard)mark(items.findIndex(b=>!b.dataset.action.startsWith('align-')))
  }
  function close(){
    popup.remove()
    popup.replaceChildren()
    items=[];index=-1
  }
  function key(e){
    if(!popup.isConnected)return false
    if(e.key==='Enter' || e.key===' '){items[index<0?0:index].click();return true}
    if(['ArrowUp','ArrowDown','ArrowLeft','ArrowRight'].includes(e.key)){
      const step=['ArrowDown','ArrowRight'].includes(e.key)?1:-1
      mark((items.length+(index===-1 && step<0?0:index)+step)%items.length)
      return true
    }
    return false
  }
  return {open,close,key,visible:()=>popup.isConnected,contains:el=>popup.contains(el)}
}
