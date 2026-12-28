# SPDX-FileCopyrightText: (C) 2026 Intel Corporation
# SPDX-License-Identifier: Apache-2.0

"""Example gvapython module: post-processes the metadata of every frame.

Replace this file (or pass your own with -p) to model your own per-frame logic;
only process_frame() is required.
"""

import json
import sys
from datetime import datetime, timezone

from gstgva import VideoFrame


def process_frame(frame: VideoFrame) -> bool:
    """Add a processing timestamp and object count to the frame's JSON message."""
    messages = frame.messages()
    if not messages:
        return True

    try:
        message = json.loads(messages[0])
    except json.JSONDecodeError as err:
        print(f"metadata_postprocess: invalid JSON message: {err}", file=sys.stderr)
        return True

    frame.remove_message(messages[0])
    message["processed_at"] = (
        datetime.now(timezone.utc).isoformat(timespec="microseconds").replace("+00:00", "Z")
    )
    message["object_count"] = len(message.get("objects", []))
    frame.add_message(json.dumps(message, ensure_ascii=False, separators=(",", ":")))
    return True  # True keeps the frame in the pipeline
