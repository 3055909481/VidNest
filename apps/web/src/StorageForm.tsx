import type { FieldSpec } from './storageCatalog'
import { visibleFields } from './storageCatalog'

export function FieldForm(props: {
  fields: FieldSpec[]
  values: Record<string, string>
  onChange: (v: Record<string, string>) => void
  columns?: 1 | 2
}) {
  const { fields, values, onChange, columns = 2 } = props
  const shown = visibleFields({ fields }, values)
  return (
    <div className={columns === 2 ? 'form-grid' : 'form-grid one'}>
      {shown.map((f) => (
        <label className="field" key={f.key + (Array.isArray(f.when)
          ? f.when.map((c) => `${c.key}:${c.equals}`).join('|')
          : f.when ? `${f.when.key}:${f.when.equals}` : '')}>
          <span className="field-label">{f.label}{f.required && <i className="req">*</i>}</span>
          {f.type === 'select' ? (
            <select value={values[f.key] ?? f.default ?? ''} onChange={(e) => onChange({ ...values, [f.key]: e.target.value })}>
              {(f.options || []).map((o) => <option key={o.value} value={o.value}>{o.label}</option>)}
            </select>
          ) : (
            <input type={f.type === 'password' ? 'password' : f.type === 'number' ? 'number' : 'text'}
              value={values[f.key] ?? ''} placeholder={f.placeholder || ''}
              onChange={(e) => onChange({ ...values, [f.key]: e.target.value })} />
          )}
          {f.help && <small className="field-help">{f.help}</small>}
        </label>
      ))}
    </div>
  )
}

export function HelpPanel(props: { title: string; help: string; doc?: string }) {
  const { title, help, doc } = props
  return (
    <details className="help-panel">
      <summary>怎么配置？{title}</summary>
      <p>{help}</p>
      {doc && <div className="hint">获取入口：{doc}</div>}
    </details>
  )
}
