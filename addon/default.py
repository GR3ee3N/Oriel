"""Start the add-on; its modules live in lib/."""
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib"))

import app  # noqa: E402

app.run()
