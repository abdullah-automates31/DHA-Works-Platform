// Saving the Introduction from the Profile tab: an optional new voice recording and the written "about" text.
// Same order as the application: upload the file first, then point the profile at it, then remove the old file.
// Injectable for unit tests.
import { isNetworkError } from '../../lib/networkError.ts';
import { saveVoice, type VoiceClient, type VoiceInput } from './voice.ts';

type Err = { name?: string; message?: string } | null;

export type IntroductionErrorKey = 'introduction.errors.voice' | 'introduction.errors.network' | 'introduction.errors.generic';
export type IntroductionResult = { ok: true; voicePath: string | null } | { ok: false; key: IntroductionErrorKey; uploadedPath?: string };

export type IntroductionClient = VoiceClient & {
  /** about: null leaves the saved text alone; an empty string clears it */
  updateDetails(args: { voicePath: string | null; about: string | null }): PromiseLike<{ error: Err }>;
};

export type IntroductionInput = VoiceInput & {
  /** the text in the box, or null when it was not changed */
  about: string | null;
};

export function introductionErrorKey(error: Err): IntroductionErrorKey {
  if (isNetworkError(error)) return 'introduction.errors.network';
  return 'introduction.errors.generic';
}

export async function saveIntroduction(client: IntroductionClient, input: IntroductionInput): Promise<IntroductionResult> {
  try {
    if (!input.newVoice && input.about === null) return { ok: true, voicePath: null };
    const result = await saveVoice(client, input, (voicePath) => client.updateDetails({ voicePath, about: input.about }));
    if (result.step === 'upload') return { ok: false, key: isNetworkError(result.error) ? 'introduction.errors.network' : 'introduction.errors.voice' };
    if (result.step === 'save') return { ok: false, key: introductionErrorKey(result.error), ...(result.uploadedPath ? { uploadedPath: result.uploadedPath } : null) };
    return { ok: true, voicePath: result.voicePath };
  } catch (thrown) {
    return { ok: false, key: isNetworkError(thrown) ? 'introduction.errors.network' : 'introduction.errors.generic' };
  }
}
