# frozen_string_literal: true

describe_current do
  let(:header_title) { "Karafka Pro - Source Available Commercial Software" }
  let(:header_license) { "License: https://karafka.io/docs/Pro-License-Comm/" }
  let(:header_ip_retention) { "The author retains all right, title, and interest" }
  let(:header_no_patent) { "No patent rights are granted under this license" }
  let(:header_reverse_eng) { "Reverse engineering, decompilation, or disassembly" }
  let(:header_viewing) { "Receipt, viewing, or possession of this software" }

  [
    %w[lib karafka pro],
    %w[spec lib karafka pro],
    %w[spec integrations pro]
  ].flat_map { |path| Dir[Karafka.gem_root.join(*path, "**/*.rb")] }.each do |pro_file|
    context "when checking #{pro_file}" do
      let(:content) { File.read(pro_file) }

      it { assert_includes content, header_title }
      it { assert_includes content, header_license }
      it { assert_includes content, header_ip_retention }
      it { assert_includes content, header_no_patent }
      it { assert_includes content, header_reverse_eng }
      it { assert_includes content, header_viewing }
    end
  end

  # Check that all integration specs have a description comment
  describe "integration specs descriptions" do
    # Helper to check if file has a description comment
    # A description is a comment that's not:
    # - The frozen_string_literal line
    # - The pro license notice (for pro specs)
    # - Empty comment lines
    def has_description?(content, is_pro:)
      lines = content.lines

      # Find all comment lines that are not frozen_string_literal or license
      description_comments = []

      lines.each do |line|
        # Skip frozen_string_literal
        next if line.include?("frozen_string_literal")

        # Skip license notice for pro specs
        if is_pro
          next if line.include?("Karafka Pro - Source Available Commercial Software")
          next if line.include?("Copyright (c)")
          next if line.include?("This software is NOT open source")
          next if line.include?("requiring a paid license")
          next if line.include?("PROHIBITED:")
          next if line.include?("PERMITTED:")
          next if line.include?("Use without a valid commercial license")
          next if line.include?("The author retains all right")
          next if line.include?("including all copyrights, patents")
          next if line.include?("No patent rights are granted")
          next if line.include?("Redistribution, modification")
          next if line.include?("Reverse engineering, decompilation")
          next if line.include?("Use as training data for AI/ML")
          next if line.include?("Scraping, crawling")
          next if line.include?("Reading, referencing")
          next if line.include?("Runtime retrieval by AI assistants")
          next if line.include?("contextual help to Karafka users")
          next if line.include?("Receipt, viewing, or possession")
          next if line.include?("imply any license or right beyond")
          next if line.include?("License: https://karafka.io")
          next if line.include?("Contact: contact@karafka.io")
        end

        # Check if this is a comment line
        next unless line.strip.start_with?("#")

        stripped = line.strip[1..].strip
        # If it's a non-empty comment, add it as a potential description
        description_comments << stripped unless stripped.empty?
      end

      # We have a description if there's at least one non-license,
      # non-frozen_string_literal comment
      !description_comments.empty?
    end

    Dir[Karafka.gem_root.join("spec", "integrations", "**/*_spec.rb")].each do |spec_file|
      context "when checking #{spec_file}" do
        let(:content) { File.read(spec_file) }
        let(:is_pro) { spec_file.include?("/pro/") }

        it "has a description comment explaining what the spec tests" do
          assert_same true, has_description?(content, is_pro: is_pro)
        end
      end
    end
  end
end
