"""Which stats say something about a player's dynasty price that the price does
not already say, and how much. Fits and tests Intel.DynastyScore.

Takes a player's market price on six days a year, his season so far, and his
price a year later. A stat earns a place if knowing it beats knowing only the
price, on seasons the fit never saw (each season is predicted from the others).

    python3 dynasty_backtest.py DIR             fit and test on expert prices
    python3 dynasty_backtest.py DIR --ktc FILE  test the same fit on KTC's own

DIR holds, all public:
    ep_weekly_{2020..2026}.csv    ffopportunity (see Client.Nflverse)
    snap_counts_{2020..2026}.csv  nflverse
    db_playerids.csv              DynastyProcess
    values/YYYY-MM-DD.csv         every version of DynastyProcess's
                                  files/values-players.csv from August 2020 on,
                                  out of its git history

The prices are expert consensus superflex ranks put on KTC's scale. They go
back to 2020; KTC's own history starts in March 2023 and is only in the
production database. FILE is that history, exported read-only:

    \\copy (select player_id, day, value from player_value_history
      where source = 'keeptradecut:sf') to 'ktc.csv' csv header

Needs pandas.
"""
import pathlib
import sys

import numpy as np
import pandas as pd

DIR = pathlib.Path(sys.argv[1])
KTC = sys.argv[sys.argv.index("--ktc") + 1] if "--ktc" in sys.argv else None
SEASONS, POSITIONS = range(2020, 2026), ["QB", "RB", "WR", "TE"]
MIN_GAMES, RECENT, MIN_VALUE, RIDGE = 5, 5, 1500, 20
# KTC's superflex value at a few overall ranks, 2026.
RANKS, VALUES = [1, 10, 25, 50, 100, 200, 300, 400, 500], [9999, 7800, 6600, 5600, 4100, 2400, 1400, 700, 300]
OFF_THE_LIST = 500  # the least a player counts as worth a year on, on the list or not
USED = {"QB": ["age"], "RB": ["age", "workload", "efficiency", "snap_trend"],
        "WR": ["age", "workload", "efficiency", "snap_trend"], "TE": ["age", "workload", "efficiency"]}
TRIED = ["age", "workload", "efficiency", "touchdown_luck", "snap_trend", "workload_trend", "target_share"]
AGE_FROM = {"QB": 32, "RB": 0, "WR": 0, "TE": 0}  # a quarterback's age counts from here
# The most a rating may move a price, in logs. Nothing here told a good young
# quarterback from a bad one (rating them up picked losers), so QBs only go down.
LOWEST, HIGHEST = -0.35, {"QB": 0.0, "RB": 0.35, "WR": 0.35, "TE": 0.35}

ids = pd.read_csv(DIR / "db_playerids.csv", dtype=str, na_values=["NA"]).dropna(subset=["gsis_id"])
born = pd.to_datetime(ids.drop_duplicates("gsis_id").set_index("gsis_id").birthdate, errors="coerce")


def prices():
    if KTC:
        frame = pd.read_csv(KTC, dtype={"player_id": str}, parse_dates=["day"])
        frame["id"] = frame.player_id.map(ids.dropna(subset=["sleeper_id"]).set_index("sleeper_id").gsis_id.to_dict())
        return {day: x.dropna(subset=["id"]).drop_duplicates("id").set_index("id").value
                for day, x in frame.groupby("day")}
    to_gsis = ids.dropna(subset=["fantasypros_id"]).set_index("fantasypros_id").gsis_id.to_dict()
    out = {}
    for path in sorted((DIR / "values").glob("*.csv")):
        frame = pd.read_csv(path, dtype={"fp_id": str})
        if path.stem >= "2020-08" and "fp_id" in frame:
            frame["id"] = frame.fp_id.map(to_gsis)
            frame = frame.dropna(subset=["id", "ecr_2qb"]).drop_duplicates("id").set_index("id")
            out[pd.Timestamp(path.stem)] = pd.Series(
                np.exp(np.interp(frame.ecr_2qb, RANKS, np.log(VALUES))), frame.index)
    return out


price = prices()
days = pd.DatetimeIndex(sorted(price))


def price_on(day):
    nearest = days[np.argmin(np.abs(days - day))]
    return price[nearest] if abs(nearest - day) <= pd.Timedelta(days=24) else None


def played(season):
    x = pd.read_csv(DIR / f"ep_weekly_{season}.csv", low_memory=False)
    x = x[x.position.isin(POSITIONS)].copy()
    snaps = pd.read_csv(DIR / f"snap_counts_{season}.csv", low_memory=False)
    snaps["player_id"] = snaps.pfr_player_id.map(ids.dropna(subset=["pfr_id"]).set_index("pfr_id").gsis_id.to_dict())
    snaps = snaps[snaps.game_type == "REG"].dropna(subset=["player_id"]).drop_duplicates(["week", "player_id"])
    x = x.merge(snaps[["week", "player_id", "offense_pct"]], on=["week", "player_id"], how="left")
    x["target_share"] = x.rec_attempt / x.rec_attempt_team.replace(0, np.nan)
    x["touchdown_luck"] = (x.rec_touchdown - x.rec_touchdown_exp + x.rush_touchdown - x.rush_touchdown_exp) * 6 \
        + (x.pass_touchdown - x.pass_touchdown_exp) * 4
    x["gap"] = x.total_fantasy_points - x.total_fantasy_points_exp
    return x.sort_values("week")


rows = []
for season in SEASONS:
    weeks = played(season)
    for week, day in ((6, f"{season}-10-17"), (10, f"{season}-11-14"), (14, f"{season}-12-12"),
                      (18, f"{season + 1}-01-20"), (18, f"{season + 1}-03-15"), (18, f"{season + 1}-07-15")):
        day = pd.Timestamp(day)
        now, later = price_on(day), price_on(day + pd.Timedelta(days=364))
        if now is None or later is None:
            continue
        so_far = weeks[weeks.week <= week]
        recent = so_far[so_far.groupby("player_id").cumcount(ascending=False) < RECENT].groupby("player_id")
        so_far = so_far.groupby("player_id")
        row = pd.DataFrame({
            "position": so_far.position.first(), "games": so_far.size(),
            "workload": so_far.total_fantasy_points_exp.mean(),
            "touchdown_luck": so_far.touchdown_luck.mean(),
            "efficiency": so_far.gap.mean() - so_far.touchdown_luck.mean(),
            "target_share": so_far.target_share.mean().fillna(0),
            "snap_trend": recent.offense_pct.mean() - so_far.offense_pct.mean(),
            "workload_trend": recent.total_fantasy_points_exp.mean() - so_far.total_fantasy_points_exp.mean()})
        row = row.join(now.rename("value"), how="inner")
        row = row[(row.value >= MIN_VALUE) & (row.games >= MIN_GAMES)]
        row["change"] = np.log(later.reindex(row.index).fillna(0).clip(lower=OFF_THE_LIST) / row.value)
        row["age"] = (day - born.reindex(row.index)).dt.days / 365.25
        rows.append(row.assign(season=season, day=day))
data = pd.concat(rows).dropna(subset=["age", "snap_trend"])
data["age"] = data.age.clip(lower=data.position.map(AGE_FROM))
data["price"] = np.log(data.value) - 8


def curve(x):
    return np.column_stack([np.ones(len(x)), x.price, x.price ** 2])


def fit(x, stats):
    """Each stat against what is typical at the price, then its effect on the change."""
    typical = {s: np.linalg.lstsq(curve(x), x[s].to_numpy(float), rcond=None)[0] for s in stats}
    base = np.linalg.lstsq(curve(x), x.change.to_numpy(float), rcond=None)[0]
    unusual = np.column_stack([x[s] - curve(x) @ typical[s] for s in stats])
    scale = unusual.std(0)
    z = unusual / scale
    effect = np.linalg.solve(z.T @ z + RIDGE * np.eye(len(stats)), z.T @ (x.change - curve(x) @ base)) / scale
    return base, typical, dict(zip(stats, effect))


def adjustment(x, model, stats):
    _, typical, effect = model
    moved = sum(effect[s] * (x[s] - curve(x) @ typical[s]) for s in stats)
    return moved.clip(LOWEST, HIGHEST[x.position.iloc[0]])


def held_out(x, stats):
    base, moved = pd.Series(0.0, range(len(x))), pd.Series(0.0, range(len(x)))
    for season in x.season.unique():
        test = (x.season == season).to_numpy()
        model = fit(x[~test], stats)
        base[test] = curve(x[test]) @ model[0]
        moved[test] = adjustment(x[test], model, stats).to_numpy()
    return base.to_numpy(), moved.to_numpy()


def gain(x, stats):
    base, moved = held_out(x, stats)
    return 1 - ((x.change - base - moved) ** 2).sum() / ((x.change - base) ** 2).sum()


def table(x, moved):
    for name, group in (("rated up 10%+", x[moved >= .1]), ("within 10%", x[abs(moved) < .1]), ("rated down 10%+", x[moved <= -.1])):
        print(f"    {name:16} {len(group):5}  kept {np.exp(group.change.median()):.0%} of value a year on, "
              f"{(group.change > 0).mean():.0%} rose")


# The fit in config, for checking against KTC's own history.
COMMITTED = {
    "QB": {"age": (-0.0630, (33.396, 0.293, -1.624))},
    "RB": {"age": (-0.0396, (25.821, -1.352, 0.139)),
           "workload": (0.0154, (9.078, 7.806, 1.672)),
           "efficiency": (0.0693, (-0.176, 0.441, 0.555)),
           "snap_trend": (0.3469, (0.001, 0.002, 0.013))},
    "WR": {"age": (-0.0497, (26.108, -0.873, -0.023)),
           "workload": (0.0363, (9.335, 6.516, 1.476)),
           "efficiency": (0.0499, (-0.152, 0.386, 0.934)),
           "snap_trend": (0.5211, (0.005, 0.003, -0.017))},
    "TE": {"age": (-0.0420, (26.824, -0.493, -0.054)),
           "workload": (0.0338, (8.244, 5.904, 1.685)),
           "efficiency": (0.0703, (0.063, 0.449, 0.309))},
}

parts = []
for position in POSITIONS:
    x = data[data.position == position]
    print(f"\n{position}: {len(x)} samples, {x.index.nunique()} players, {x.season.nunique()} seasons")
    if KTC:
        effect = {s: e for s, (e, _) in COMMITTED[position].items()}
        typical = {s: np.array(t) for s, (_, t) in COMMITTED[position].items()}
        moved = adjustment(x, (None, typical, effect), USED[position])
        print("  the fit in config, on KTC's own prices:")
        parts.append(x.assign(moved=moved))
        table(x, moved)
        continue
    if x.season.nunique() > 2:
        print("  unexplained change removed, held-out seasons:")
        print("    alone:        " + ", ".join(f"{s} {gain(x, [s]):+.1%}" for s in TRIED))
        print("    added to age: " + ", ".join(f"{s} {gain(x, ['age', s]):+.1%}" for s in TRIED[1:]))
        print(f"    used ({', '.join(USED[position])}): {gain(x, USED[position]):+.1%}")
        moved = held_out(x, USED[position])[1]
        parts.append(x.assign(moved=moved))
        table(x, moved)
    _, typical, effect = fit(x, USED[position])
    print("  fit on every season (effect, typical at the price):")
    for s in USED[position]:
        print(f'    "{s}": ({effect[s]:.4f}, ({", ".join(f"{t:.3f}" for t in typical[s])})),')

if parts:
    every = pd.concat(parts)
    print("\nEveryone:" if KTC else "\nEveryone, held out:")
    table(every, every.moved)
    for season, x in every.groupby("season"):
        up, down = x[x.moved >= .1], x[x.moved <= -.1]
        print(f"    {season}: rated up kept {np.exp(up.change.median()):.0%}, rated down {np.exp(down.change.median()):.0%}")
