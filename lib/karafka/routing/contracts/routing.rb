# frozen_string_literal: true

module Karafka
  module Routing
    # Namespace for cross-group routing contracts (mode-specific contracts live under
    # `Routing::ConsumerGroups::Contracts` / `Routing::ShareGroups::Contracts`).
    module Contracts
      # Ensures that routing wide rules are obeyed
      class Routing < Karafka::Contracts::Base
        configure do |config|
          config.error_messages = YAML.safe_load_file(
            File.join(Karafka.gem_root, "config", "locales", "errors.yml")
          ).fetch("en").fetch("validations").fetch("routing")
        end

        # Ensures that group names are unique across all the group types. Kafka uses a single
        # group-id namespace for consumer groups and share groups (KIP-932), so the same name
        # cannot describe both a consumer group and a share group
        virtual do |data, errors|
          next unless errors.empty?

          ids = data.map { |group| group[:id] }

          next if ids.size == ids.uniq.size

          [[%i[groups], :names_not_unique]]
        end

        # Ensures, that when declarative topics strict requirement is on, all topics have
        # declarative definition (including DLQ and share-group topics). It will ignore routing
        # pattern topics because those topics are virtual
        virtual do |data, errors|
          next unless errors.empty?
          # Do not validate declaratives unless required and explicitly enabled
          next unless Karafka::App.config.strict_declarative_topics

          # Collects declarative topics. Please note, that any topic that has a `#topic` reference,
          # will be declarative by default unless explicitly disabled. This however does not apply
          # to the DLQ definitions
          dec_topics = Set.new
          # All topics including the DLQ topics names that are marked as active
          topics = Set.new
          repository = Karafka::App.declaratives.repository

          data.each do |group|
            group[:topics].each do |topic|
              dec = topic[:declaratives]

              # Share-group topics (KIP-932) and their DLQ targets (Pro) have no routing
              # declaratives, so they need an active declaration from `declaratives.draw`
              unless dec
                share_dlq = topic[:dead_letter_queue]
                share_topics = [topic[:name]]
                # `topic: false` dispatches nothing, so there is no target to declare
                if share_dlq && share_dlq[:active] && share_dlq[:topic].is_a?(String)
                  share_topics << share_dlq[:topic]
                end

                share_topics.each do |share_topic|
                  topics << share_topic
                  dec_topics << share_topic if repository.find(share_topic)&.active?
                end

                next
              end

              pat = topic[:patterns]
              # Ignore pattern topics because they won't exist and should not be declarative managed
              topics << topic[:name] if !pat || !pat[:active]

              dead_letter_queue = topic[:dead_letter_queue]
              topics << dead_letter_queue[:topic] if dead_letter_queue[:active]

              dec_topics << topic[:name] if dec[:active]
            end
          end

          missing_dec = topics - dec_topics

          next if missing_dec.empty?

          missing_dec.map do |topic_name|
            [
              [:topics, topic_name],
              :without_declarative_definition
            ]
          end
        end
      end
    end
  end
end
