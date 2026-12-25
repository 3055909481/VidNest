// iOS 风格深色弹出菜单（对齐 VidHub 的「···」与长按菜单）
export interface MenuItem {
  label: string; icon?: string; onClick?: () => void; danger?: boolean; checked?: boolean; highlight?: boolean; sep?: boolean; keepOpen?: boolean
  subLabel?: string; subTone?: 'loading' | 'done' | 'error'
}

export default function PopupMenu(props: {
  items: MenuItem[]; side?: 'left' | 'right' | 'center'; onClose: () => void; maskClassName?: string; className?: string
}) {
  const { items, side = 'right', onClose, maskClassName, className } = props
  return (
    <div className={maskClassName || 'vh-menu-mask'} onClick={onClose}>
      <div className={`vh-menu ${side === 'right' ? '' : side} ${className || ''}`.trim()} onClick={(e) => e.stopPropagation()}>
        {items.map((it, i) => it.sep
          ? <div className="vh-menu-sep" key={`sep-${i}`} />
          : <button className={`${it.danger ? 'vh-menu-item danger' : it.highlight ? 'vh-menu-item selected' : 'vh-menu-item'}${it.subLabel ? ' has-sub' : ''}`.trim()} key={it.label + i}
              aria-pressed={it.highlight ? true : undefined}
              onClick={() => { it.onClick?.(); if (!it.keepOpen) onClose() }}>
              <span className="mi-text">
                <span className="mi-title">{it.label}</span>
                {it.subLabel ? <small className={`mi-sub${it.subTone ? ` st-${it.subTone}` : ''}`}>{it.subLabel}</small> : null}
              </span>
              {(!it.highlight && (it.checked || it.icon)) ? <span className="mi">{it.checked ? '✓' : it.icon}</span> : null}
            </button>)}
      </div>
    </div>
  )
}
