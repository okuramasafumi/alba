# frozen_string_literal: true

module Alba
  # Helpers that keep Ractor handling in one place and are no-ops on Rubies without Ractor.main?
  # @api private
  module RactorSupport
    AWARE = Object.const_defined?(:Ractor) && ::Ractor.respond_to?(:main?)
    private_constant :AWARE

    # @return [Boolean] true unless running in a non-main Ractor
    def self.main?
      !AWARE || ::Ractor.main?
    end

    # @return [Boolean] true if this Ruby can make objects shareable
    def self.aware?
      AWARE
    end

    # @param object [Object]
    # @return [Object] the object made shareable, or untouched on Rubies without Ractor.main?
    def self.shareable(object)
      AWARE ? ::Ractor.make_shareable(object) : object
    end
  end
end
