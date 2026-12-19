# Pins for the import map (javascript_importmap_tags in the layout): a
# logical name from app/javascript or vendor/javascript, or a URL. Turbo
# (MIT) is kept in vendor/javascript/@hotwired/turbo.js, so the binary
# serves everything a page needs and no CDN is involved. To update it:
#   cybertrain importmap pin @hotwired/turbo --download
pin "application"
pin "@hotwired/turbo" # @8.0.12
