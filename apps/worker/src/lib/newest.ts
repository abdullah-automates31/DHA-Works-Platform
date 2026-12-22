// Keeps slow, old answers off the screen. Every request takes a number; an answer lands only when nothing newer has landed.
export type Newest = {
  /** Take a number just before asking the server. */
  ask(): number;
  /** May this answer be shown? A failure never blocks an older request that is still on its way and may succeed. */
  lands(asked: number, ok: boolean): boolean;
  /** Refuse every answer still on its way (the screen now shows something else, such as another tab). */
  forget(): void;
};

export function createNewest(): Newest {
  let asked = 0;
  let shown = 0;
  return {
    ask: () => ++asked,
    lands(number, ok) {
      if (number <= shown) return false;
      if (ok) shown = number;
      return true;
    },
    forget() {
      shown = asked;
    },
  };
}
