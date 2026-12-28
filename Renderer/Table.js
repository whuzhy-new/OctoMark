// Row and column indices in the editor always refer to visible cells.
// The Markdown alignment rule is syntax, never a selectable row.
export function emptyTable(rows=3,columns=3){
  const row='|'+'   |'.repeat(columns)
  return [row,'|'+' --- |'.repeat(columns),...Array(rows-1).fill(row)].join('\n')
}
