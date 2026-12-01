"""Where local, unpublished data lives.

The repository holds code, card definitions and scrubbed game tapes. Model
checkpoints, compiled kernels, caches and private recordings stay outside it,
under one data root chosen by the user.
"""

import os
from pathlib import Path

REPOSITORY = Path(__file__).resolve().parents[1]
DATA_ROOT_VARIABLE = "MTGAI_DATA"


def data_root():
    """``$MTGAI_DATA``, or ``.local`` beside the code when it is not set."""
    configured = os.environ.get(DATA_ROOT_VARIABLE)
    return (
        Path(configured).expanduser().resolve() if configured else REPOSITORY / ".local"
    )


def data_path(*parts):
    return data_root().joinpath(*parts)
