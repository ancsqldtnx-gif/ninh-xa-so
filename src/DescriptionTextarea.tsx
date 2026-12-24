import { useEffect, useRef, type TextareaHTMLAttributes } from 'react'
import './description-fields.css'

type DescriptionTextareaProps = TextareaHTMLAttributes<HTMLTextAreaElement>

export default function DescriptionTextarea({ className = '', rows = 4, onInput, ...props }: DescriptionTextareaProps) {
  const fieldRef = useRef<HTMLTextAreaElement>(null)

  function resizeField(field: HTMLTextAreaElement) {
    field.style.height = 'auto'
    // Measure the full guidance text as well as entered text, including on narrow screens.
    const mirror = field.cloneNode(false) as HTMLTextAreaElement
    mirror.removeAttribute('id')
    mirror.removeAttribute('name')
    mirror.setAttribute('aria-hidden', 'true')
    mirror.tabIndex = -1
    mirror.value = field.value || field.placeholder
    const width = field.getBoundingClientRect().width
    if (!width) return
    Object.assign(mirror.style, {
      position: 'fixed', visibility: 'hidden', pointerEvents: 'none',
      left: '-10000px', top: '0', width: width + 'px',
      height: '0', minHeight: '0', maxHeight: 'none', overflow: 'hidden',
    })
    document.body.appendChild(mirror)
    const style = getComputedStyle(field)
    const border = parseFloat(style.borderTopWidth) + parseFloat(style.borderBottomWidth)
    const needed = mirror.scrollHeight + border
    mirror.remove()
    const maxHeight = field.value ? 320 : Math.max(320, needed)
    field.style.height = Math.min(Math.max(needed, 1), maxHeight) + 'px'
    field.style.overflowY = needed > maxHeight ? 'auto' : 'hidden'
  }

  useEffect(() => {
    const field = fieldRef.current
    if (!field) return
    resizeField(field)
    let lastWidth = field.getBoundingClientRect().width
    const observer = new ResizeObserver(() => {
      const width = field.getBoundingClientRect().width
      if (width !== lastWidth) {
        lastWidth = width
        resizeField(field)
      }
    })
    observer.observe(field)
    return () => observer.disconnect()
  }, [props.value, props.placeholder])

  return <textarea
    {...props}
    ref={fieldRef}
    rows={rows}
    className={['description-field', className].filter(Boolean).join(' ')}
    onInput={event => {
      resizeField(event.currentTarget)
      onInput?.(event)
    }}
  />
}
