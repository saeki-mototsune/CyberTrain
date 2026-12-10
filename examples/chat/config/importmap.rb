# Pins for the import map: a logical name from app/javascript or
# vendor/javascript, or a URL.
pin "application"
# Turbo 8.0.12 (MIT, from the @hotwired/turbo package's
# dist/turbo.es2017-esm.js), kept in vendor/javascript so the binary
# serves everything a page needs and no CDN is involved.
pin "@hotwired/turbo", to: "turbo.js"
