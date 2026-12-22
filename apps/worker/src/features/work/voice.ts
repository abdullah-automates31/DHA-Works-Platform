// The voice introduction file, shared by the application ("Your work") and Profile > Introduction: upload it, point the profile at
// it, and leave no file behind that nothing uses. Injectable for unit tests.
import { isNetworkError } from '../../lib/networkError.ts';

type Err = { name?: string; message?: string } | null;

export type VoiceClient = {
  uploadVoice(bytes: ArrayBuffer): PromiseLike<{ path: string | null; error: Err }>;
  deleteVoice(path: string): PromiseLike<unknown>;
  /** the voice file the profile points at now; null when it could not be read */
  savedVoice(): PromiseLike<{ path: string | null } | null>;
};

export type VoiceInput = {
  /** a new recording, or null to keep the saved one */
  newVoice: ArrayBuffer | null;
  /** the file the new recording replaces */
  previousVoicePath: string | null;
  /** this same recording, already in storage from an earlier try: it is not uploaded again */
  uploadedVoicePath?: string | null;
  /** another recording left in storage by an earlier try; removed once the new one is saved */
  strayVoicePath?: string | null;
};

export type VoiceSaved =
  | { step: 'saved'; voicePath: string | null }
  | { step: 'upload'; error: Err }
  /** uploadedPath: the file is still in storage, so the next try can use it again */
  | { step: 'save'; error: Err; uploadedPath?: string };

/** Best effort and never waited for: a clean-up must not delay or change what the worker sees. */
export function dropVoice(client: Pick<VoiceClient, 'deleteVoice'>, path: string): void {
  try {
    void Promise.resolve(client.deleteVoice(path)).catch(() => undefined);
  } catch {
    // nothing to do
  }
}

const asError = (thrown: unknown): Err => (thrown instanceof Error ? thrown : { message: String(thrown) });

export async function saveVoice(client: VoiceClient, input: VoiceInput, save: (voicePath: string | null) => PromiseLike<{ error: Err }>): Promise<VoiceSaved> {
  let voicePath: string | null = null;
  if (input.newVoice) {
    voicePath = input.uploadedVoicePath ?? null;
    if (!voicePath) {
      const uploaded = await client.uploadVoice(input.newVoice);
      if (uploaded.error || !uploaded.path) return { step: 'upload', error: uploaded.error };
      voicePath = uploaded.path;
    }
  }

  // Sent again after an earlier try, which may already have put this file on the profile.
  const again = voicePath !== null && voicePath === input.uploadedVoicePath;

  let error: Err;
  try {
    error = (await save(voicePath)).error;
  } catch (thrown) {
    error = asError(thrown);
  }
  if (error && voicePath) {
    if (again || isNetworkError(error)) {
      // The profile may already use this file (the answer was lost, or an earlier try got this far), and storage does not protect a
      // file in use. So look first; when that fails too, keep the file for the next try.
      const now = await Promise.resolve()
        .then(() => client.savedVoice())
        .catch(() => null);
      if (!now) return { step: 'save', error, uploadedPath: voicePath };
      if (now.path === voicePath) {
        if (again) return { step: 'save', error, uploadedPath: voicePath }; // on the profile since the earlier try: says nothing about this one
        error = null;
      }
    }
    if (error) dropVoice(client, voicePath);
  }
  if (error) return { step: 'save', error };

  if (voicePath) {
    for (const old of new Set([input.previousVoicePath, input.strayVoicePath])) if (old && old !== voicePath) dropVoice(client, old);
  }
  return { step: 'saved', voicePath };
}
