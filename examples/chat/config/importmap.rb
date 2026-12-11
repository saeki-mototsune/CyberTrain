# Pins for the import map: a logical name from app/javascript or
# vendor/javascript, or a URL.
pin "application"
# Turbo (MIT), kept in vendor/javascript/@hotwired/turbo.js so the binary
# serves everything a page needs and no CDN is involved. To update it:
#   cybertrain importmap pin @hotwired/turbo --download
pin "@hotwired/turbo" # @8.0.12
