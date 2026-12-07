# frozen_string_literal: true

module Karafka
  class Admin
    module Contracts
      # Contract for consumer group ids passed to the consumer group describe API
      class ConsumerGroupIds < Karafka::Contracts::Base
        configure do |config|
          config.error_messages = YAML.safe_load_file(
            File.join(Karafka.gem_root, "config", "locales", "errors.yml")
          ).fetch("en").fetch("validations").fetch("admin").fetch("consumer_group_ids")
        end

        # librdkafka asserts that the broker describes the exact requested id. For an id that is
        # not valid UTF-8 it does not, and the failed assertion aborts the whole process.
        required(:group_ids) do |val|
          val.is_a?(Array) && val.all? do |group_id|
            group_id.is_a?(String) &&
              String.new(group_id, encoding: Encoding::UTF_8).valid_encoding?
          end
        end
      end
    end
  end
end
