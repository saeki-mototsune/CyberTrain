class OpenedElseController < OpenedController
  allow_unauthenticated_access except: [:index]
end
