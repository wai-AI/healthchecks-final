"""Finish Healthchecks email delivery during the Lambda invocation."""
from pathlib import Path

module = Path("/opt/healthchecks/hc/lib/emails.py")
source = module.read_text(encoding="utf-8")

# The pinned image has one email-thread launch in this module. Run its
# existing send method before Lambda can freeze the execution environment.
if source.count(".start()") != 1 or "self.message.send()" not in source:
    raise SystemExit("Unexpected Healthchecks email helper in the base image")

fixed = source.replace(".start()", ".run()", 1)
compile(fixed, str(module), "exec")
module.write_text(fixed, encoding="utf-8")
