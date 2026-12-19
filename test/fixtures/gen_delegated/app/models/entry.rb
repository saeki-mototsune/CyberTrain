class Entry
  delegated_type :entryable, types: %w[Message Comment], dependent: :destroy
end
