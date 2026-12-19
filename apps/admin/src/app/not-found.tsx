import type { Metadata } from 'next';
import Link from 'next/link';
import { GoBackButton } from '@/components/GoBackButton';
import styles from './not-found.module.css';

export const metadata: Metadata = { title: 'Page not found' };

// A link that leads nowhere (an old or mistyped address, or a record that no longer exists).
// It says nothing about which record or why, so it cannot be used to find out what exists.
function HouseIcon() {
  return (
    <svg viewBox="0 0 24 24" fill="currentColor" aria-hidden="true">
      <path d="M12 3.2 3 10.6c-.4.3-.2.9.3.9H5v8.1c0 .5.4.9.9.9h3.5v-5.4c0-.5.4-.9.9-.9h3.4c.5 0 .9.4.9.9v5.4h3.5c.5 0 .9-.4.9-.9v-8.1h1.7c.5 0 .7-.6.3-.9L12 3.2Z" />
    </svg>
  );
}

function BackArrow() {
  return (
    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.4" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
      <path d="M20 12H5" />
      <path d="m11 6-6 6 6 6" />
    </svg>
  );
}

export default function NotFound() {
  return (
    <div className={styles.page}>
      <div className={styles.circleTopLeft} />
      <div className={styles.circleBottomA} />
      <div className={styles.circleBottomB} />
      <main className={styles.column}>
        <div className={styles.brand}>
          {/* eslint-disable-next-line @next/next/no-img-element */}
          <img src="/dha-crest.png" alt="DHA Karachi" />
          <span className={styles.brandRule} aria-hidden="true" />
          <span className={styles.brandName}>DHA Works</span>
        </div>

        <div className={styles.main}>
          <div className={styles.code} role="img" aria-label="Error 404">
            <span>4</span>
            <span className={styles.zero} style={{ color: '#fff' }}>
              <HouseIcon />
            </span>
            <span>4</span>
          </div>
          <h1 className={styles.title}>We can&apos;t find that page</h1>
          <p className={styles.text}>The page you are looking for might have been removed, had its name changed, or is temporarily unavailable.</p>

          <div className={styles.actions}>
            <Link className={`${styles.btn} ${styles.primary}`} href="/dashboard">
              <HouseIcon />
              Go to Home
            </Link>
            <GoBackButton className={`${styles.btn} ${styles.secondary}`} fallbackHref="/dashboard">
              <BackArrow />
              Go Back
            </GoBackButton>
          </div>
        </div>

        <div className={styles.footer}>
          <span>
            DHA Works <span className={styles.dot}>•</span> Karachi
          </span>
        </div>
      </main>
    </div>
  );
}
