// Motion tokens: every duration, easing, distance and scale the app's motion uses. Components read these (as classes
// or as motion options); features never write their own numbers. Reduced motion is honored by the `motion-reduce:`
// classes below and by NSH, which lands every motion at its end when the user asks for less.

import { createMotion, type Motion } from "nsh";

export const duration = {
  /** A hover wash, a color change. */
  instant: 120,
  /** A press, a control's state. */
  fast: 180,
  /** Moving into place: a glyph swap, a selection sliding, a popup leaving. */
  base: 240,
  /** Reveals: a dialog or menu opening, a message arriving. */
  slow: 360,
} as const;

/** Distances in points. */
export const distance = { label: 4, popup: 8, enter: 16 } as const;

/** A press's soft settle. */
export const settle = [0.22, 1, 0.36, 1] as const;

/** Classes, so controls share one transition: */
export const transition = {
  /** Washes and colors. */
  colors: "transition-colors duration-120 ease-out",
  /** A press that scales the whole control (buttons). */
  press: "transition duration-180 ease-out active:scale-[0.97] motion-reduce:active:scale-100",
  /** An icon button presses a little deeper. */
  pressIcon: "transition duration-180 ease-out active:scale-[0.95] motion-reduce:active:scale-100",
  /** A glyph that turns (a disclosure chevron). */
  turn: "transition-transform duration-240 ease-in-out",
} as const;

/** How a message or row enters: a rise and a fade. Capped so a long list never waits. */
export function enterDelay(index: number): number {
  return Math.min(index, 10) * 40;
}

/** Popups grow from their trigger: from 0.97 and transparent, slid toward it, and leave the same way, faster. */
export const popup = {
  starting: "opacity-0 scale-[0.97] -translate-y-2",
  ending: "opacity-0 scale-[0.97] -translate-y-1",
  class: "transition duration-240 ease-out",
} as const;

/**
 * A row or message arriving: in a wave (rising 8pt, 40ms apart) while its page opens at `opened`, and on its own,
 * quickly, after that, so rows scrolled into view never wait. Create it once, in the row's body.
 */
export function arrive(index: number, opened: number, rise: number = distance.popup): Motion {
  const wave = Date.now() - opened < 600;
  return createMotion({
    initial: { opacity: 0, translateY: rise },
    enter: {
      keyframes: { opacity: [0, 1], translateY: [rise, 0] },
      duration: wave ? duration.slow : duration.fast,
      delay: wave ? enterDelay(index) : 0,
      easing: "easeOut",
    },
  });
}

/** Something that appears in place (a status line, an error, a row's actions): a fade, rising 4pt. */
export function reveal(): Motion {
  return createMotion({
    initial: { opacity: 0, translateY: distance.label },
    enter: { keyframes: { opacity: [0, 1], translateY: [distance.label, 0] }, duration: duration.base, easing: "easeOut" },
  });
}
