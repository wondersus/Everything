"""Check geometry captured by the app's existing --motion-check toolbar clicks."""
import json
from pathlib import Path
import sys


def check(report):
    if report.get("error"):
        raise AssertionError(report["error"])
    origins = report["nativeSplitDetailOrigins"]
    widths = report["nativeSplitDetailWidths"]
    rows = report["nativeSplitSidebarRowWidths"]
    assert len(origins) == len(widths) == len(rows) == report["nativeSplitTransitions"] == 8
    animated = any(report["eventTransitionIntermediatePositions"].values())
    expanded = origins[1][-1]
    assert 184 <= expanded <= 255, expanded
    right = widths[0][-1]  # first click hides the sidebar
    samples = 0
    for i, (xs, ws, rs) in enumerate(zip(origins, widths, rows)):
        assert xs and len(xs) == len(ws) == len(rs), f"missing frame data for click {i+1}"
        opening = i % 2 == 1
        assert abs(xs[-1] - (expanded if opening else 0)) <= 1, f"wrong endpoint for click {i+1}"
        # A view can have the correct final width after visibly jumping half
        # a column. Check the right edge throughout, independent of frame rate.
        drift = max(abs(x + w - right) for x, w in zip(xs, ws))
        assert drift <= 1, f"click {i+1}: result area drifted by {drift:g} pt"
        assert all(-1 <= x <= expanded + 1 for x in xs), f"overshoot on click {i+1}"
        direction = 1 if opening else -1
        assert all((b - a) * direction >= -1 for a, b in zip(xs, xs[1:])), f"reversed on click {i+1}"
        if animated:
            assert any(0 < x < expanded for x in xs), f"no intermediate sample on click {i+1}"
        assert min(rs) > 0 and max(rs) - min(rs) <= 1, f"sidebar rows reflowed on click {i+1}"
        samples += len(xs)
    return samples


if __name__ == "__main__":
    result = json.loads(Path(sys.argv[1]).read_text())
    print(f"PASS: 8 toolbar clicks, {check(result)} layout samples")
