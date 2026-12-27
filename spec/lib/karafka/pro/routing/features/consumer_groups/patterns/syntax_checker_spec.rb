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
  #
  # Stacked repetitions make Ruby warn when it compiles them. The warning is about the pattern,
  # not about this spec, and the suite fails on any warning, so they are built quietly
  quiet = lambda do |source|
    verbose = $VERBOSE
    $VERBOSE = nil

    Regexp.new(source)
  ensure
    $VERBOSE = verbose
  end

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
    # Anchors outside of a bracket class. Dropping `\A` is no safe form: in `a|\Ab` the second
    # branch would then match anywhere
    [/\At/, [["\\A", "^"]], []],
    [/t\z/, [["\\z", "$"]], []],
    [/t\Z/, [["\\Z", "$"]], [["\\Z", "$"]]],
    # Shorthands no engine reads the way Ruby does
    [/t\h/, [["\\h", "[0-9a-fA-F]"]], [["\\h", "[0-9a-fA-F]"]]],
    [/t\H/, [["\\H", "[^0-9a-fA-F]"]], [["\\H", "[^0-9a-fA-F]"]]],
    [/t\R/, [["\\R", nil]], [["\\R", nil]]],
    [/t\G/, [["\\G", nil]], [["\\G", nil]]],
    [/t\n/, [["\\n", nil]], []],
    [/t\0/, [["\\0", nil]], []],
    [/t\a/, [["\\a", nil]], []],
    [/t\f/, [["\\f", nil]], []],
    [/t\v/, [["\\v", nil]], []],
    [/t\r/, [["\\r", nil]], []],
    [/t\t/, [["\\t", nil]], []],
    [/t\x41/, [["\\x", nil]], []],
    # Property escapes: glibc rejects every one of them, RE2/J the POSIX-style names. The `/u`
    # on the `\P{L}` row: JRuby compiles an ASCII-only `\P{}` as US-ASCII and rejects the name
    [/t\p{L}/, [["\\p", nil]], []],
    [/t\P{L}/u, [["\\P", nil]], []],
    [/t\p{Lu}/, [["\\p", nil]], []],
    [/t\p{Greek}/, [["\\p", nil]], []],
    [/t\p{^L}/, [["\\p", nil]], []],
    [/t\p{Alnum}a/, [["\\p", nil]], [["\\p{Alnum}", nil]]],
    [/t\p{Word}/, [["\\p", nil]], [["\\p{Word}", nil]]],
    [/t\p{alnum}/, [["\\p", nil]], [["\\p{alnum}", nil]]],
    [/t\p{^Digit}/, [["\\p", nil]], [["\\p{^Digit}", nil]]],
    [/t\P{Alpha}/, [["\\P", nil]], [["\\P{Alpha}", nil]]],
    # Shorthands inside a bracket class, where glibc takes the backslash as a member. The safe
    # form of `\D` and `\W` depends on the rest of the class, so they have none
    [/tenant-[^\d].*/, [["\\d in []", "0-9"]], []],
    [Regexp.new("[\\d]"), [["\\d in []", "0-9"]], []],
    [Regexp.new("[\\D]"), [["\\D in []", nil]], []],
    [/[a-z0-9]/, [], []],
    [Regexp.new("[\\w-]"), [["\\w in []", "a-zA-Z0-9_"]], []],
    [Regexp.new("[\\W]"), [["\\W in []", nil]], []],
    [Regexp.new("[\\s]"), [["\\s in []", nil]], []],
    [Regexp.new("[\\h]"), [["\\h in []", "0-9a-fA-F"]], [["\\h in []", "0-9a-fA-F"]]],
    [Regexp.new("[\\H]"), [["\\H in []", nil]], [["\\H in []", nil]]],
    [Regexp.new("[\\n]"), [["\\n in []", nil]], []],
    [Regexp.new("[\\a]"), [["\\a in []", nil]], []],
    [Regexp.new("[\\f]"), [["\\f in []", nil]], []],
    [Regexp.new("[\\r]"), [["\\r in []", nil]], []],
    [Regexp.new("[\\t]"), [["\\t in []", nil]], []],
    [Regexp.new("[\\v]"), [["\\v in []", nil]], []],
    [Regexp.new("[\\x41]"), [["\\x in []", nil]], []],
    [Regexp.new("[\\056]"), [["\\0 in []", nil]], []],
    [Regexp.new("[\\S]"), [["\\S in []", nil]], []],
    # A `]` right after `[` is a member of the class, so the `\d` below is still inside it
    [quiet.call("[]\\d]"), [["\\d in []", "0-9"]], []],
    [Regexp.new("[\\p{L}]"), [["\\p in []", nil]], []],
    [Regexp.new("[\\p{Alnum}]a"), [["\\p in []", nil]], [["\\p{Alnum} in []", nil]]],
    [Regexp.new("[\\P{Alpha}]a"), [["\\P in []", nil]], [["\\P{Alpha} in []", nil]]],
    # Backreferences: glibc reads them the way Ruby does, RE2/J rejects them
    [/(a)\1/, [], [["\\1", nil]]],
    [/(a)(b)\2/, [], [["\\2", nil]]],
    [/(a)(a)(a)(a)(a)(a)(a)(a)\8/, [], [["\\8", nil]]],
    # Octal escapes: RE2/J reads them as Ruby, glibc takes the first digit as a backreference
    # and inside a bracket class all of them as plain members
    [/a\56b/, [["\\56", nil]], []],
    [/(a)\11/, [["\\11", nil]], []],
    [/\77/, [["\\77", nil]], []],
    [/\101/, [["\\101", nil]], []],
    [/\1011/, [["\\101", nil]], []],
    [/\618/, [["\\61", nil]], []],
    [Regexp.new("[\\56]"), [["\\56 in []", nil]], []],
    [Regexp.new("[\\77]"), [["\\77 in []", nil]], []],
    [Regexp.new("[\\101]"), [["\\101 in []", nil]], []],
    # RE2/J rejects an escape of one digit inside a bracket class
    [Regexp.new("[\\1]"), [["\\1 in []", nil]], [["\\1 in []", nil]]],
    [Regexp.new("[\\7]"), [["\\7 in []", nil]], [["\\7 in []", nil]]],
    [Regexp.new("[\\8]"), [], [["\\8 in []", nil]]],
    [Regexp.new("[\\9]"), [], [["\\9 in []", nil]]],
    # POSIX classes: glibc rejects its GNU extensions and every negated class
    [/[[:alpha:]]/, [], []],
    [/[[:alpha:]\d]/, [["\\d in []", "0-9"]], []],
    [/[[:word:]]a/, [["[:word:]", nil]], []],
    [/[[:ascii:]]a/, [["[:ascii:]", nil]], []],
    [/[[:^alpha:]]a/, [["[:^alpha:]", nil]], []],
    # Dashes and brackets inside a bracket class
    [Regexp.new("[a\\-z]"), [["\\- in []", "put - last in the class"]], []],
    [Regexp.new("[a\\-]"), [], []],
    [Regexp.new("[\\]]"), [["\\] in []", "put ] first in the class"]], []],
    [Regexp.new("[a\\.]"), [], []],
    [Regexp.new("[a\\_x]"), [], []],
    [Regexp.new("[a\\\\]"), [], []],
    # Groups no engine opens the way Ruby does
    [/(?=a)/, [["(?=", nil]], [["(?=", nil]]],
    [/(?!a)/, [["(?!", nil]], [["(?!", nil]]],
    [/(?<=a)/, [["(?<=", nil]], [["(?<=", nil]]],
    [/(?<!a)/, [["(?<!", nil]], [["(?<!", nil]]],
    [/(?>a)/, [["(?>", nil]], [["(?>", nil]]],
    [/(?:a)/, [["(?:", "(...)"]], []],
    [/(?<n>a)/, [["(?<name>", "(...)"]], [["(?<name>", "(...)"]]],
    [/(?'n'a)/, [["(?'name'", "(...)"]], [["(?'name'", "(...)"]]],
    # A comment group: both engines reject it and its text is not pattern
    [/(?#c)a/, [["(?#", "remove the comment"]], [["(?#", "remove the comment"]]],
    [/(?#\d)a/, [["(?#", "remove the comment"]], [["(?#", "remove the comment"]]],
    [/(?#\)\h)a/, [["(?#", "remove the comment"]], [["(?#", "remove the comment"]]],
    # An empty match and a conditional group: both engines reject them
    [/(?~ab)/, [["(?~", nil]], [["(?~", nil]]],
    [/(a)?(?(1)b|d)/, [["(?(", nil]], [["(?(", nil]]],
    # Inline flags
    [/(?i:a)/, [["(?i)", "spell both cases, e.g. [Aa]"]], []],
    [/(?m:a)/, [["(?m)", nil]], []],
    [/(?u:a)/, [["(?u)", nil]], [["(?u)", nil]]],
    [/(?x:a)/, [["(?x)", "remove the spaces and comments the flag adds"]],
      [["(?x)", "remove the spaces and comments the flag adds"]]],
    [/(?-mix:a)/, [["(?-mix)", "interpolate Regexp#source instead of the whole regexp"]],
      [["(?-mix)", "interpolate Regexp#source instead of the whole regexp"]]],
    # Only the letters before the `-` are on: Ruby writes `(?i-mx:` for an interpolated `/i`,
    # so it needs the case advice, and `(?-i:` turns the case off, so it needs none
    [/(?i-mx:a)/, [["(?i-mx)", "spell both cases, e.g. [Aa]"]],
      [["(?i-mx)", "spell both cases, e.g. [Aa]"]]],
    [/(?-i:a)/, [["(?-i)", nil]], []],
    # Lazy quantifiers after a repetition that requires at least one: glibc reads the `?` as a
    # quantifier of its own and makes the repetition optional, so it matches more topics
    [/a+?b/, [["+?", "+"]], []],
    [/a{1,2}?b/, [["{1,2}?", "{1,2}"]], []],
    [Regexp.new("a{1,}?b"), [["{1,}?", "{1,}"]], []],
    # `{n}?` with n >= 1: Ruby and glibc read it as optional, RE2/J as exactly n
    [/a{2}?b/, [], [["{2}?", "(x{2})?"]]],
    # Lazy quantifiers after a repetition that already allowed none: glibc reads them as
    # optional too, which matches the same topics as Ruby, so they are not reported
    [/a*?b/, [], []],
    [/a??b/, [], []],
    [/a{0}?b/, [], []],
    [/a{0,3}?b/, [], []],
    [/a{,3}?b/, [], [["{,3}", "{0,3}"]]],
    # Possessive quantifiers: RE2/J has none of them. glibc reads `?+` as `(x?)+`, which
    # matches topics Ruby does not, so it is reported on classic too; the others are not
    [/a*+b/, [], [["*+", "*"]]],
    [/a++b/, [], [["++", "+"]]],
    [/a?+b/, [["?+", "?"]], [["?+", "?"]]],
    # `{n}+` and `{n,m}+`: Ruby reads them as a repetition of a repetition, so the safe form
    # keeps that shape
    [/a{2}+b/, [], [["{2}+", "(x{2})+"]]],
    [/a{2,3}+b/, [], [["{2,3}+", "(x{2,3})+"]]],
    [/a{,3}b/, [], [["{,3}", "{0,3}"]]],
    [/a{,3}+b/, [], [["{,3}", "{0,3}"], ["{,3}+", "(x{0,3})+"]]],
    # Stacked repetitions: RE2/J rejects the nesting. glibc reads two plain operators in a
    # row the way Ruby does
    [quiet.call("a**"), [], [["**", nil]]],
    [quiet.call("a+*b"), [], [["+*", nil]]],
    [quiet.call("a?*b"), [], [["?*", nil]]],
    [quiet.call("a*{2}"), [], [["*{2}", nil]]],
    [quiet.call("a{2}*"), [], [["{2}*", nil]]],
    [quiet.call("a{2}{2}"), [], [["{2}{2}", nil]]],
    [quiet.call("a{1,2}{2}"), [], [["{1,2}{2}", nil]]],
    [quiet.call("a*?{2}"), [], [["*?{2}", nil]]],
    [quiet.call("a{2}{2,}"), [], [["{2}{2,}", nil]]],
    [quiet.call("a{2}{2,3}"), [], [["{2}{2,3}", nil]]],
    # `{,n}` is text for RE2/J, so it nests nothing there
    [quiet.call("a*{,2}"), [], [["{,2}", "{0,2}"]]],
    # A lazy `?` between the two still makes the first one optional for glibc, unless the second
    # one allows none anyway
    [quiet.call("a+?+b"), [["+?", nil]], [["+?+", nil]]],
    [quiet.call("a+?{2}b"), [["+?", nil]], [["+?{2}", nil]]],
    [quiet.call("a{1,2}?{2,}b"), [["{1,2}?", nil]], [["{1,2}?{2,}", nil]]],
    [quiet.call("a{2,}?{1,2}b"), [["{2,}?", nil]], [["{2,}?{1,2}", nil]]],
    [quiet.call("a+?*b"), [], [["+?*", nil]]],
    [quiet.call("a+??b"), [], [["+??", nil]]],
    [quiet.call("a+?{0,2}b"), [], [["+?{0,2}", nil]]],
    [quiet.call("a*?+b"), [], [["*?+", nil]]],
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
    %w[
      Alnum Alpha Blank Cntrl Digit Graph Lower Print Punct Space Upper XDigit Word ASCII
    ].each do |name|
      it "expect to report the #{name} property on the consumer protocol" do
        expect(findings(Regexp.new("\\p{#{name}}"), :consumer)).to eq([["\\p{#{name}}", nil]])
      end
    end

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

    context "when an escape starts with a digit that no octal number has" do
      it "expect to report the first digit on the consumer protocol" do
        expect(findings(/\81/, :consumer)).to eq([["\\8", nil]])
      end
    end

    context "when a lazy repetition has a lower limit with a leading zero" do
      it "expect to report it on the classic protocol" do
        expect(findings(/a{01,2}?b/, :classic)).to eq([["{01,2}?", "{01,2}"]])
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
