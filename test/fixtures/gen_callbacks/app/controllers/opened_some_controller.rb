class OpenedSomeController < OpenedController
  allow_unauthenticated_access only: [:index]
end
