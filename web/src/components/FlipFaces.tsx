export function FlipFaces({ angle, front, back }: { angle: number; front: React.ReactNode; back: React.ReactNode }) {
  return (
    <div className="flip-inner" style={{ transform: `rotateY(${angle}deg)` }}>
      <div className="flip-face">{front}</div>
      <div className="flip-face back">{back}</div>
    </div>
  )
}
