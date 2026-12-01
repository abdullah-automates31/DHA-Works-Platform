// Profile strength: how complete the worker's profile is. Pure and unit tested.
//
// It is a DISPLAY ONLY number. It never affects job matching, rankings, the Top rated badge, verification or whether the worker
// may take jobs (all of that is decided in the database from other data), and nothing here is sent anywhere.
//
// Nine items count equally: six REQUIRED ones (DHA staff refuse an application without them, so an approved worker has them all)
// and three OPTIONAL improvements the worker may add any time: About you, experience and a voice introduction.

export type StrengthKey = 'name' | 'phone' | 'cnic' | 'photo' | 'trade' | 'area' | 'about' | 'experience' | 'voice';

export type StrengthInput = {
  fullName: string | null | undefined;
  phone: string | null | undefined;
  cnic: string | null | undefined;
  /** The profile picture or the verification photo is on file. */
  hasPhoto: boolean;
  tradeCount: number;
  areaCount: number;
  about: string | null | undefined;
  experienceYears: number | null | undefined;
  hasVoiceIntro: boolean;
};

export type StrengthItem = { key: StrengthKey; required: boolean; done: boolean };

export type Strength = {
  percent: number;
  items: StrengthItem[];
  /** Optional improvements still open, in the order they are suggested. */
  todo: StrengthKey[];
  /** True when every required item is present. */
  requiredComplete: boolean;
};

const filled = (value: string | null | undefined): boolean => typeof value === 'string' && value.trim().length > 0;

export function profileStrength(input: StrengthInput): Strength {
  const items: StrengthItem[] = [
    { key: 'name', required: true, done: filled(input.fullName) },
    { key: 'phone', required: true, done: filled(input.phone) },
    { key: 'cnic', required: true, done: filled(input.cnic) },
    { key: 'photo', required: true, done: input.hasPhoto },
    { key: 'trade', required: true, done: input.tradeCount > 0 },
    { key: 'area', required: true, done: input.areaCount > 0 },
    { key: 'about', required: false, done: filled(input.about) },
    { key: 'experience', required: false, done: typeof input.experienceYears === 'number' && input.experienceYears >= 0 },
    { key: 'voice', required: false, done: input.hasVoiceIntro },
  ];
  const done = items.filter((i) => i.done).length;
  return {
    percent: Math.round((done / items.length) * 100),
    items,
    todo: items.filter((i) => !i.required && !i.done).map((i) => i.key),
    requiredComplete: items.every((i) => !i.required || i.done),
  };
}

/** Where each open improvement is fixed: the introduction screen (About you, voice) or Professional details (experience). */
export const STRENGTH_ROUTE: Record<'about' | 'experience' | 'voice', '/introduction' | '/settings/professional'> = {
  about: '/introduction',
  voice: '/introduction',
  experience: '/settings/professional',
};
