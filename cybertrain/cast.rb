# Safe wrappers for Cast methods
alias_method :int_orig, :int
def self.int(v)
  begin; int_orig(v); rescue StandardError; nil; end
end

alias_method :int_or_nil_orig, :int_or_nil

def self.int_or_nil(v)
  begin; int_or_nil_orig(v); rescue StandardError; nil; end
end

alias_method :str_orig, :str

def self.str(v)
  begin; str_orig(v); rescue StandardError; ""; end
end

alias_method :str_or_nil_orig, :str_or_nil

def self.str_or_nil(v)
  begin; str_or_nil_orig(v); rescue StandardError; nil; end
end

alias_method :binary_orig, :binary

def self.binary(v)
  begin; binary_orig(v); rescue StandardError; ""; end
end

alias_method :binary_or_nil_orig, :binary_or_nil

def self.binary_or_nil(v)
  begin; binary_or_nil_orig(v); rescue StandardError; nil; end
end

alias_method :float_orig, :float

def self.float(v)
  begin; float_orig(v); rescue StandardError; 0.0; end
end

alias_method :float_or_nil_orig, :float_or_nil

def self.float_or_nil(v)
  begin; float_or_nil_orig(v); rescue ArgumentError, TypeError; nil; end
end

alias_method :bool_orig, :bool

def self.bool(v)
  begin; bool_orig(v); rescue StandardError; false; end
end

alias_method :bool_or_nil_orig, :bool_or_nil

def self.bool_or_nil(v)
  begin; bool_or_nil_orig(v); rescue ArgumentError, TypeError; nil; end
end

alias_method :time_or_nil_orig, :time_or_nil

def self.time_or_nil(v)
  begin; time_or_nil_orig(v); rescue ArgumentError, TypeError; nil; end
end

alias_method :to_sql_orig, :to_sql

def self.to_sql(v)
  begin; to_sql_orig(v); rescue ArgumentError, TypeError; v; end
end
