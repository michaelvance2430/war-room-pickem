export function bowlPoints(picks: Record<string,string>, finals: Record<string,string>, deadHand: boolean, complete: boolean) {
  const raw = Object.entries(finals).filter(([id,winner]) => winner !== "PUSH" && picks[id] === winner).length * 4;
  return deadHand && complete ? Math.round(raw * (raw >= 60 ? 1.5 : 0.5)) : raw;
}

export function cfpPoints(picks: Record<string,string>, finals: Record<string,string>) {
  return Object.entries(finals).reduce((sum,[id,winner]) => {
    if (picks[id] !== winner) return sum;
    const points = id.startsWith("r1") ? 1 : id.startsWith("q") ? 2 : id.startsWith("s") ? 4 : id === "final" ? 8 : 0;
    return sum + points;
  },0);
}
