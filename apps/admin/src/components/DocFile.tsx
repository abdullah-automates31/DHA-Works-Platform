import { isPdf } from '@/lib/format';
import { Icon } from './ui';

/** One stored document, opened full size in a new tab. A PDF (a police certificate may be one) cannot be drawn as a picture, so it gets a labelled tile. */
export function DocFile({ path, url, label, height, width }: { path: string; url: string; label: string; height: number; width?: number }) {
  const pdf = isPdf(path);
  return (
    <a href={url} target="_blank" rel="noopener noreferrer" className="doc" style={{ height, width, overflow: 'hidden' }} aria-label={pdf ? `Open ${label} (PDF)` : `Open ${label} full size`}>
      {pdf ? (
        <span className="col b" style={{ alignItems: 'center', gap: 6, fontSize: 13, color: 'var(--g)' }}>
          <Icon size={28}><path d="M6 3h8l4 4v14H6zM14 3v4h4M9 12h6M9 16h6" /></Icon>
          Open the PDF
        </span>
      ) : (
        // eslint-disable-next-line @next/next/no-img-element
        <img src={url} alt={label} loading="lazy" decoding="async" style={{ width: '100%', height: '100%', objectFit: 'cover' }} />
      )}
    </a>
  );
}
