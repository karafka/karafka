# frozen_string_literal: true

module Karafka
  class Admin
    module Contracts
      # Contract for topic names passed to the topics and consumer groups admin APIs
      class TopicNames < Karafka::Contracts::Base
        configure do |config|
          config.error_messages = YAML.safe_load_file(
            File.join(Karafka.gem_root, "config", "locales", "errors.yml")
          ).fetch("en").fetch("validations").fetch("admin").fetch("topic_names")
        end

        # librdkafka gets names as C strings, so it cuts a name at its first null byte and acts
        # on another topic
        required(:topic_names) do |val|
          val.is_a?(Array) && val.none? { |topic_name| topic_name.to_s.b.include?("\0") }
        end
      end
    end
  end
end
