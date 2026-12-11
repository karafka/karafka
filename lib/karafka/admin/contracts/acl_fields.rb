# frozen_string_literal: true

module Karafka
  class Admin
    module Contracts
      # Contract for the string fields of an ACL rule passed to the ACLs admin API
      class AclFields < Karafka::Contracts::Base
        configure do |config|
          config.error_messages = YAML.safe_load_file(
            File.join(Karafka.gem_root, "config", "locales", "errors.yml")
          ).fetch("en").fetch("validations").fetch("admin").fetch("acl_fields")
        end

        # librdkafka gets these as C strings, so it cuts one at its first null byte and acts
        # on another resource, principal or host
        %i[resource_name principal host].each do |field|
          optional(field) do |val|
            val.nil? || !val.to_s.b.include?("\0")
          end
        end
      end
    end
  end
end
