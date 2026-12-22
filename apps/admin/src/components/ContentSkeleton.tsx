/** Grey bars in the place of content that is still loading. */
export function ContentSkeleton({ className }: { className?: string }) {
  return (
    <div className={`card col${className ? ` ${className}` : ''}`} role="status" aria-label="Loading">
      {['40%', '100%', '100%', '100%', '70%'].map((w, i) => <div key={i} className="skel" style={{ width: w }} />)}
    </div>
  );
}
