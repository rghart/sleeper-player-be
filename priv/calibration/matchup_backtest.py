"""Whether opponent-adjusted points allowed (Intel.Matchups) say anything about
the next game, and how much shrinkage makes the number honest.

For every week 5-17 since 2020, rates each defense at each position on the
games before it, then compares the rating with how far the position group it
faced that week beat its own average. `r` is how well the rating ranks
matchups. `slope` is how much of the rated difference really showed up: 1.00
means a defense rated +2 gave up 2 more.

    python3 matchup_backtest.py DIR

DIR holds ffopportunity's ep_weekly_{2020..2026}.csv. Needs pandas.
"""
import sys

import numpy as np
import pandas as pd

POSITIONS, SEASONS, ROUNDS = ["QB", "RB", "WR", "TE"], range(2020, 2027), 20

columns = ["season", "week", "game_id", "posteam", "position", "total_fantasy_points"]
weeks = pd.concat(pd.read_csv(f"{sys.argv[1]}/ep_weekly_{s}.csv", usecols=columns) for s in SEASONS)
weeks = weeks[weeks.position.isin(POSITIONS)]
games = weeks.pivot_table(index=["season", "week", "game_id", "posteam"], columns="position",
                          values="total_fantasy_points", aggfunc="sum", fill_value=0).reset_index()
teams = games.game_id.str.split("_", expand=True)
games["defense"] = np.where(teams[2] == games.posteam, teams[3], teams[2])


def rate(before, position, shrink):
    """Offense and defense effects on a position's points, fitted together."""
    offense, o = np.unique(before.posteam, return_inverse=True)
    defense, d = np.unique(before.defense, return_inverse=True)
    points = before[position].to_numpy(float)
    mean, off, dfn = points.mean(), np.zeros(len(offense)), np.zeros(len(defense))
    for _ in range(ROUNDS):
        off = np.bincount(o, points - mean - dfn[d], len(off)) / (np.bincount(o) + shrink)
        dfn = np.bincount(d, points - mean - off[o], len(dfn)) / (np.bincount(d) + shrink)
    return dict(zip(defense, dfn))


rows = []
for (season, week), now in games.groupby(["season", "week"]):
    if week < 5 or week > 17:
        continue
    before = games[(games.season == season) & (games.week < week)]
    for position in POSITIONS:
        usual = before.groupby("posteam")[position].mean()
        ratings = {"raw": (before.groupby("defense")[position].mean() - before[position].mean()).to_dict()}
        recent = before[before.week >= week - 5]
        ratings["last 5"] = (recent.groupby("defense")[position].mean() - recent[position].mean()).to_dict()
        for shrink in (0, 4, 8, 16, 24):
            ratings[f"adjusted, {shrink}"] = rate(before, position, shrink)
        for team, defense, points in zip(now.posteam, now.defense, now[position]):
            if team in usual:
                rows.append({"position": position, "beat": points - usual[team],
                             **{name: r.get(defense, 0) for name, r in ratings.items()}})
out = pd.DataFrame(rows)
names = [c for c in out if c not in ("position", "beat")]
for position, x in out.groupby("position"):
    print(position, len(x), " | ".join(
        f"{n}: r={x[n].corr(x.beat):.3f} slope={np.polyfit(x[n], x.beat, 1)[0]:.2f}" for n in names))
    best, worst = x[x["adjusted, 16"] >= x["adjusted, 16"].quantile(0.8)], x[x["adjusted, 16"] <= x["adjusted, 16"].quantile(0.2)]
    print(f"   easiest fifth of matchups {best.beat.mean():+.1f}, hardest fifth {worst.beat.mean():+.1f}")
