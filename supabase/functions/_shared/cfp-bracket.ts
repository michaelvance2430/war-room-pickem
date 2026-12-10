export const CFB_CFP_GAME_ORDER = [
  "r1a", "r1b", "r1c", "r1d",
  "q1", "q2", "q3", "q4",
  "s1", "s2", "final",
] as const;

export function cfpMatchups(
  seeds: string[],
  picks: Record<string, string>
): Record<(typeof CFB_CFP_GAME_ORDER)[number], readonly [string, string]> {
  const winner = (id: string) => picks[id] || "TBD";
  return {
    r1a: [seeds[4] || "Seed 5", seeds[11] || "Seed 12"],
    r1b: [seeds[7] || "Seed 8", seeds[8] || "Seed 9"],
    r1c: [seeds[6] || "Seed 7", seeds[9] || "Seed 10"],
    r1d: [seeds[5] || "Seed 6", seeds[10] || "Seed 11"],
    q1: [seeds[3] || "Seed 4", winner("r1a")],
    q2: [seeds[0] || "Seed 1", winner("r1b")],
    q3: [seeds[1] || "Seed 2", winner("r1c")],
    q4: [seeds[2] || "Seed 3", winner("r1d")],
    s1: [winner("q1"), winner("q2")],
    s2: [winner("q3"), winner("q4")],
    final: [winner("s1"), winner("s2")],
  };
}

