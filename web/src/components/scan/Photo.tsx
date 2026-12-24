import { useState, type ReactNode } from 'react'
import { api } from '../../api/client'
import type { ScanPhoto } from '../../api/types'

/** A scanned photo; a tap shows it over the whole screen, another tap closes it. With children, those are what you tap. */
export default function Photo({ of, className = '', children }: { of: ScanPhoto; className?: string; children?: ReactNode }) {
  const [open, setOpen] = useState(false)
  const url = api.scanImageUrl(of)
  return (
    <>
      <button type="button" className={children ? 'btn ghost small' : `photo-button ${className}`} title="Open the photo" onClick={() => setOpen(true)}>
        {children ?? <img src={url} alt="The scanned photo" />}
      </button>
      {open && (
        <button type="button" className="photo-full" aria-label="Close the photo" onClick={() => setOpen(false)}>
          <img src={url} alt="The scanned photo" />
        </button>
      )}
    </>
  )
}
