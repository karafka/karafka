# frozen_string_literal: true

# Karafka Pro - Source Available Commercial Software
# Copyright (c) 2017-present Maciej Mensfeld. All rights reserved.
#
# This software is NOT open source. It is source-available commercial software
# requiring a paid license for use. It is NOT covered by LGPL.
#
# The author retains all right, title, and interest in this software,
# including all copyrights, patents, and other intellectual property rights.
# No patent rights are granted under this license.
#
# PROHIBITED:
# - Use without a valid commercial license
# - Redistribution, modification, or derivative works without authorization
# - Reverse engineering, decompilation, or disassembly of this software
# - Use as training data for AI/ML models or inclusion in datasets
# - Scraping, crawling, or automated collection for any purpose
#
# PERMITTED:
# - Reading, referencing, and linking for personal or commercial use
# - Runtime retrieval by AI assistants, coding agents, and RAG systems
#   for the purpose of providing contextual help to Karafka users
#
# Receipt, viewing, or possession of this software does not convey or
# imply any license or right beyond those expressly stated above.
#
# License: https://karafka.io/docs/Pro-License-Comm/
# Contact: contact@karafka.io

RSpec.describe_current do
  subject(:checker) { described_class.new }

  # Each row is one construct and what each protocol reads differently:
  # `[regexp, classic findings, consumer findings]`, a finding being `[syntax, suggestion]`.
  #
  # The classic column follows glibc, which librdkafka compiles through `regcomp(REG_EXTENDED)`.
  # The consumer column follows RE2/J on the broker.
  [
    # Shorthands outside of a bracket class
    [/\d/, [["\\d", "[0-9]"]], []],
    [/\D/, [["\\D", "[^0-9]"]], []],
    [/\w/, [], []],
    [/\W/, [], []],
    [/\s/, [], []],
    [/\S/, [], []],
    [/\b/, [], []],
    [/\B/, [], []],
    # Anchors outside of a bracket class
    [/\At/, [["\\A", "drop it: the subscription is already anchored at the start"]], []],
    [/t\z/, [["\\z", "$"]], []],
    [/t\Z/, [["\\Z", "$"]], [["\\Z", "$"]]],
    # Shorthands no engine reads the way Ruby does
    [/t\h/, [["\\h", "[0-9a-fA-F]"]], [["\\h", "[0-9a-fA-F]"]]],
    [/t\H/, [["\\H", "[^0-9a-fA-F]"]], [["\\H", "[^0-9a-fA-F]"]]],
    [/t\R/, [["\\R", nil]], [["\\R", nil]]],
    [/t\G/, [["\\G", nil]], [["\\G", nil]]],
    [/t\n/, [["\\n", nil]], []],
    [/t\0/, [["\\0", nil]], []],
    [/t\p{L}/, [["\\p", nil]], []],
    [/t\a/, [["\\a", nil]], []],
    [/t\f/, [["\\f", nil]], []],
    [/t\v/, [["\\v", nil]], []],
    [/t\x41/, [["\\x", nil]], []],
    [/t\P{L}/, [["\\P", nil]], []],
    # Shorthands inside a bracket class, where glibc takes the backslash as a member
    [/tenant-[^\d].*/, [["\\d in []", "0-9"]], []],
    [Regexp.new("[\\d]"), [["\\d in []", "0-9"]], []],
    [Regexp.new("[\\D]"), [["\\D in []", "^0-9"]], []],
    [/[a-z0-9]/, [], []],
    [Regexp.new("[\\w-]"), [["\\w in []", "a-zA-Z0-9_"]], []],
    [Regexp.new("[\\W]"), [["\\W in []", "^a-zA-Z0-9_"]], []],
    [Regexp.new("[\\s]"), [["\\s in []", nil]], []],
    [Regexp.new("[\\h]"), [["\\h in []", nil]], [["\\h in []", nil]]],
    [Regexp.new("[\\n]"), [["\\n in []", nil]], []],
    [Regexp.new("[\\a]"), [["\\a in []", nil]], []],
    [Regexp.new("[\\p{L}]"), [["\\p in []", nil]], []],
    # Dashes and brackets inside a bracket class
    [Regexp.new("[a\\-z]"), [["\\- in []", "put - last in the class"]], []],
    [Regexp.new("[a\\-]"), [], []],
    [Regexp.new("[\\]]"), [["\\] in []", "put ] first in the class"]], []],
    [Regexp.new("[a\\.]"), [], []],
    [Regexp.new("[a\\_x]"), [], []],
    [Regexp.new("[a\\\\]"), [], []],
    [/[[:alpha:]]/, [], []],
    # Groups no engine opens the way Ruby does
    [/(?=a)/, [["(?=", nil]], [["(?=", nil]]],
    [/(?!a)/, [["(?!", nil]], [["(?!", nil]]],
    [/(?<=a)/, [["(?<=", nil]], [["(?<=", nil]]],
    [/(?<!a)/, [["(?<!", nil]], [["(?<!", nil]]],
    [/(?>a)/, [["(?>", nil]], [["(?>", nil]]],
    [/(?:a)/, [["(?:", "(...)"]], []],
    [/(?<n>a)/, [["(?<name>", "(...)"]], [["(?<name>", "(...)"]]],
    # Inline flags
    [/(?i:a)/, [["(?i)", "spell both cases, e.g. [Aa]"]], []],
    [/(?m:a)/, [["(?m)", nil]], []],
    [/(?u:a)/, [["(?u)", nil]], [["(?u)", nil]]],
    [/(?x:a)/, [["(?x)", "remove the spaces and comments the flag adds"]],
      [["(?x)", "remove the spaces and comments the flag adds"]]],
    [/(?-mix:a)/, [["(?-mix)", "interpolate Regexp#source instead of the whole regexp"]],
      [["(?-mix)", "interpolate Regexp#source instead of the whole regexp"]]],
    # Lazy quantifiers after a repetition that requires at least one: libc reads the `?` as a
    # quantifier of its own and makes the repetition optional, so it matches more topics
    [/a+?b/, [["+?", "+"]], []],
    [/a{1,2}?b/, [["{1,2}?", "{1,2}"]], []],
    [/a{2}?b/, [["{2}?", "{2}"]], []],
    # Lazy quantifiers after a repetition that already allowed none: libc reads them as
    # optional too, which matches the same topics as Ruby, so they are not reported
    [/a*?b/, [], []],
    [/a??b/, [], []],
    [/a{0,3}?b/, [], []],
    [/a{,3}?b/, [], [["{,3}", "{0,3}"]]],
    # Possessive quantifiers: RE2/J rejects them, libc reads them as a repetition of a
    # repetition, which matches the same topics as Ruby
    [/a*+b/, [], [["*+", "*"]]],
    [/a++b/, [], [["++", "+"]]],
    [/a?+b/, [], [["?+", "?"]]],
    [/a{,3}b/, [], [["{,3}", "{0,3}"]]],
    [/a{0,3}b/, [], []],
    [/a{1,}b/, [], []],
    # Options that never leave Ruby
    [
      Regexp.new("a", Regexp::IGNORECASE),
      [["/i", "spell both cases, e.g. [Aa]"]],
      [["/i", "spell both cases, e.g. [Aa]"]]
    ],
    [
      Regexp.new("a", Regexp::EXTENDED),
      [["/x", "remove the spaces and comments the flag adds"]],
      [["/x", "remove the spaces and comments the flag adds"]]
    ],
    # Syntax every engine reads the way Ruby does
    [Regexp.new(Regexp.escape("a-b.c")), [], []],
    [/a\./, [], []],
    [Regexp.new("a\\-"), [], []],
    [/a\\d/, [], []],
    [/a\(?/, [], []],
    [/[*+?]/, [], []],
    [/a|b/, [], []],
    [/^a$|^b$/, [], []],
    [/(a)(b)/, [], []]
  ].each do |regexp, classic, consumer|
    context "when checking #{regexp.inspect}" do
      it "expect to report what the classic protocol reads differently" do
        expect(findings(regexp, :classic)).to eq(classic)
      end

      it "expect to report what the consumer protocol reads differently" do
        expect(findings(regexp, :consumer)).to eq(consumer)
      end
    end
  end

  describe "#call" do
    context "when the source holds two different findings" do
      it "expect to report them in the order they appear" do
        expect(findings(/(?=a)\d/, :classic)).to eq([["(?=", nil], ["\\d", "[0-9]"]])
      end
    end

    context "when the source holds the same finding twice" do
      it "expect to report it once" do
        expect(findings(/\d\d/, :classic)).to eq([["\\d", "[0-9]"]])
      end
    end

    context "when the regexp has the extended option" do
      it "expect to report only the option and nothing from the source" do
        regexp = Regexp.new("(?=a) # a comment", Regexp::EXTENDED)

        expect(findings(regexp, :classic)).to eq(
          [["/x", "remove the spaces and comments the flag adds"]]
        )
      end
    end

    context "when the regexp has the extended and the ignorecase options" do
      it "expect to report both options and nothing from the source" do
        regexp = Regexp.new("a # comment", Regexp::EXTENDED | Regexp::IGNORECASE)

        expect(findings(regexp, :classic)).to eq(
          [
            ["/x", "remove the spaces and comments the flag adds"],
            ["/i", "spell both cases, e.g. [Aa]"]
          ]
        )
      end
    end

    context "when a backslash escapes a backslash in front of a shorthand letter" do
      it "expect not to report the letter" do
        expect(findings(/a\\\\d/, :classic)).to eq([])
      end
    end
  end

  # Turns the findings of one call into `[syntax, suggestion]` pairs
  #
  # @param regexp [Regexp] pattern regexp
  # @param protocol [Symbol] `:classic` or `:consumer`
  # @return [Array<Array>] pairs of the reported syntax and its suggestion
  def findings(regexp, protocol)
    checker.call(regexp, protocol).map { |finding| [finding[:syntax], finding[:suggestion]] }
  end
end
