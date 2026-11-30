module Garnet::UI
  # Base class for errors raised by `garnet-ui`.
  #
  # Raised directly for misuse of UI state, such as reentrant advancement or
  # dispatch, or calling an `Event` method after its dispatch has ended.
  # Invalid arguments (including `TextInputError` for invalid text edits)
  # still raise `ArgumentError`.
  class Error < Garnet::Error
  end

  # Raised when a closed `Root`, `Router`, `Interaction` or component scope
  # is used.
  class ClosedError < Error
  end
end
