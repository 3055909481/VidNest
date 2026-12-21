// iOS 风格深色弹出菜单（对齐 VidHub 的「···」与长按菜单）
export interface MenuItem {
  label: string; icon?: string; onClick?: () => void; danger?: boolean; checked?: boolean; sep?: boolean; keepOpen?: boolean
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
          : <button className={it.danger ? 'vh-menu-item danger' : 'vh-menu-item'} key={it.label + i}
              onClick={() => { it.onClick?.(); if (!it.keepOpen) onClose() }}>
              <span>{it.label}</span>
              <span className="mi">{it.checked ? '✓' : it.icon || ''}</span>
            </button>)}
      </div>
    </div>
  )
}
