// Submitting the application from W03b: trades, details, optional voice file, then submit_for_review.
// Every step is safe to repeat, so a failure part-way just means "try again". Injectable for unit tests.
import { isNetworkError } from '../../lib/networkError.ts';
import { saveVoice, type VoiceClient, type VoiceInput } from './voice.ts';

export type SubmitErrorKey =
  | 'work.errors.trades'
  | 'work.errors.areas'
  | 'work.errors.documents'
  | 'work.errors.identity'
  | 'work.errors.locked'
  | 'work.errors.voice'
  | 'work.errors.network'
  | 'work.errors.generic';

/** uploadedPath: this recording is in storage, so the next try can use it again */
export type SubmitResult = { ok: true } | { ok: false; key: SubmitErrorKey; uploadedPath?: string };

type Err = { name?: string; message?: string } | null;

export type SubmitClient = VoiceClient & {
  setCategories(ids: number[]): PromiseLike<{ error: Err }>;
  setAreas(phases: number[]): PromiseLike<{ error: Err }>;
  /** about: null leaves the saved text alone; an empty string clears it */
  updateDetails(args: { years: number | null; fee: number | null; voicePath: string | null; about: string | null }): PromiseLike<{ error: Err }>;
  submit(): PromiseLike<{ error: Err }>;
};

export type SubmitInput = VoiceInput & {
  tradeIds: number[];
  /** the DHA phases the worker works in; at least one is required before submitting */
  areas: number[];
  years: number | null;
  fee: number | null;
  /** the written introduction; leave out (or null) to keep what is saved, '' to clear it */
  about?: string | null;
};

export function submitErrorKey(error: Err): SubmitErrorKey {
  const text = `${error?.name ?? ''} ${error?.message ?? ''}`.toLowerCase();
  if (text.includes('choose at least one trade') || text.includes('unknown or inactive trade')) return 'work.errors.trades';
  if (text.includes('choose at least one area') || text.includes('choose at least one phase') || text.includes('unknown or inactive phase')) return 'work.errors.areas';
  if (text.includes('both sides of your cnic') || text.includes('profile photo') || text.includes('police certificate')) {
    return 'work.errors.documents';
  }
  if (text.includes('name, phone and cnic')) return 'work.errors.identity';
  if (text.includes('not applicable') || text.includes('not available for your account')) return 'work.errors.locked';
  if (isNetworkError(error)) return 'work.errors.network';
  return 'work.errors.generic';
}

export async function submitApplication(client: SubmitClient, input: SubmitInput): Promise<SubmitResult> {
  let kept = input.newVoice && input.uploadedVoicePath ? { uploadedPath: input.uploadedVoicePath } : null;
  try {
    const categories = await client.setCategories(input.tradeIds);
    if (categories.error) return { ok: false, key: submitErrorKey(categories.error), ...kept };
    const areas = await client.setAreas(input.areas);
    if (areas.error) return { ok: false, key: submitErrorKey(areas.error), ...kept };

    const details = await saveVoice(client, input, (voicePath) => client.updateDetails({ years: input.years, fee: input.fee, voicePath, about: input.about ?? null }));
    if (details.step === 'upload') return { ok: false, key: isNetworkError(details.error) ? 'work.errors.network' : 'work.errors.voice' };
    if (details.step === 'save') return { ok: false, key: submitErrorKey(details.error), ...(details.uploadedPath ? { uploadedPath: details.uploadedPath } : null) };
    // The profile uses the new file from here on: if the last step fails, the next try must not send the recording again.
    if (details.voicePath) kept = { uploadedPath: details.voicePath };

    const submitted = await client.submit();
    if (submitted.error) {
      // A repeat tap or a second device: it is already submitted, which is what the worker wanted.
      if ((submitted.error.message ?? '').toLowerCase().includes('already submitted')) return { ok: true };
      return { ok: false, key: submitErrorKey(submitted.error), ...kept };
    }
    return { ok: true };
  } catch (thrown) {
    return { ok: false, key: isNetworkError(thrown) ? 'work.errors.network' : 'work.errors.generic', ...kept };
  }
}
