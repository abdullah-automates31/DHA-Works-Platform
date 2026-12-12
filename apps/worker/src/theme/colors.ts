// Tokens from DHA-Works-UI/SPEC.md and worker/screens/dww.css. Do not invent new colours here.
export const colors = {
  green: '#0B3A73',
  greenDark: '#082B57',
  greenMid: '#0E4486',
  gold: '#A9CDF6',
  // Selected / step states: sky blue with dark text. Stars: amber.
  selected: '#A9CDF6',
  onSelected: '#0A1F38',
  star: '#C77700',
  goldOnDark: '#A9CDF6',
  background: '#F4F6F9',
  surface: '#FFFFFF',
  ink: '#0A1F38',
  muted: '#3D4E5B',
  line: '#DBE4EE',
  mint: '#E9EEF6',
  onGreenMuted: '#B2C4DA',
  placeholder: '#CAD7E6',
  // Status chips: background / text
  chip: {
    wait: { bg: '#D6DFEB', fg: '#0B3A73' },
    scheduled: { bg: '#D6DFEB', fg: '#0B3A73' },
    inProgress: { bg: '#C3D2E6', fg: '#082B57' },
    done: { bg: '#E3E9F2', fg: '#0E4486' },
    declined: { bg: '#FADCDA', fg: '#99191A' },
  },
  // Sign-in screen (worker/screens/Main.dc.html) uses its own values.
  signIn: {
    paper: '#F4F6F9',
    hero: '#0B3A73',
    heroSubtitle: '#B2C4DA',
    heroBody: '#CCD8E6',
    heroRing: 'rgba(169,205,246,0.3)',
    chipBg: 'rgba(255,255,255,0.08)',
    chipBorder: 'rgba(255,255,255,0.22)',
    fieldBorder: '#B7C6D8',
    fieldText: '#2A3A4A',
    footnote: '#5B6B7A',
  },
} as const;
