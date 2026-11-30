from app.ai.sarvam import CHUNK_MAX, chunk_plan, sarvam_language


def test_chunks_cut_in_silences_and_never_exceed_the_limit():
    silences = [(9.0, 9.6), (20.0, 20.8), (26.0, 26.4), (51.0, 51.5)]
    plan = chunk_plan(70.0, silences)
    assert plan[0] == (0.0, 26.2)  # last silence inside the 28 s window
    assert all(b - a <= CHUNK_MAX + 1e-9 for a, b in plan)
    assert plan[-1][1] == 70.0
    assert all(plan[i][1] == plan[i + 1][0] for i in range(len(plan) - 1))  # no gaps


def test_no_silence_falls_back_to_hard_cuts():
    assert chunk_plan(60.0, []) == [(0.0, 28.0), (28.0, 56.0), (56.0, 60.0)]
    assert chunk_plan(10.0, []) == [(0.0, 10.0)]


def test_language_preferences():
    assert sarvam_language("hi") == ("hi-IN", "verbatim")
    assert sarvam_language("en-IN") == ("en-IN", "verbatim")
    assert sarvam_language("hi-en") == ("unknown", "codemix")
    assert sarvam_language("auto") == ("unknown", "verbatim")
    assert sarvam_language("fr") == ("unknown", "verbatim")
