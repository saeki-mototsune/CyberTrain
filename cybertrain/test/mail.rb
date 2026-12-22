# cybertrain/test/mail -- every mail assertion (docs/design.md D84, D98):
# those on delivered mail (cybertrain/test/mail/deliveries, which needs
# cybertrain/mailer alone) and those on mail queued with deliver_later
# (cybertrain/test/mail/later, which needs cybertrain/mailer/later and so
# the job queue).
require "cybertrain/test/mail/deliveries"
require "cybertrain/test/mail/later"
