import { useEffect, useRef, type TextareaHTMLAttributes } from 'react'
import './description-fields.css'

type DescriptionTextareaProps = TextareaHTMLAttributes<HTMLTextAreaElement>

export default function DescriptionTextarea({ className = '', rows = 4, onInput, ...props }: DescriptionTextareaProps) {
  const fieldRef = useRef<HTMLTextAreaElement>(null)

  function resizeField(field: HTMLTextAreaElement) {
    field.style.height = 'auto'
    const maxHeight = 320
    field.style.height = Math.min(field.scrollHeight, maxHeight) + 'px'
    field.style.overflowY = field.scrollHeight > maxHeight ? 'auto' : 'hidden'
  }

  useEffect(() => {
    if (fieldRef.current) resizeField(fieldRef.current)
  }, [props.value])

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
