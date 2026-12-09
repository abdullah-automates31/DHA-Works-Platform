'use client';

/** Opens the browser's print dialog (print, or Save as PDF). */
export function PrintButton() {
  return (
    <button type="button" className="btn sm noprint" onClick={() => window.print()}>
      Print or save as PDF
    </button>
  );
}
