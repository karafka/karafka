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
  # The classic column follows glibc, which librdkafka compiles through `regcomp(REG_EXTENDED)`
  # on the hosts whose precompiled gems Karafka ships. The musl rows are in their own table
  # below. The consumer column follows RE2/J on the broker and also holds what glibc rejects,
  # because librdkafka compiles the subscription with it first. Every row was checked against
  # the engines, not just reasoned about.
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
    # Shorthands outside of a bracket class. glibc takes `\d \D` as the letter and the control
    # characters as the letter, while RE2/J and musl read them the way Ruby does
    [/\d/, [["\\d", "[0-9]"]], []],
    [/\D/, [["\\D", "[^0-9]"]], []],
    [/\w/, [], []],
    [/\W/, [], []],
    [/\s/, [], []],
    [/\S/, [], []],
    [/\b/, [], []],
    [/\B/, [], []],
    [/t\v/, [["\\v", nil]], []],
    [/t\e/, [["\\e", nil]], [["\\e", nil]]],
    [/t\n/, [["\\n", nil]], []],
    [/t\0/, [["\\0", nil]], []],
    [/t\a/, [["\\a", nil]], []],
    [/t\f/, [["\\f", nil]], []],
    [/t\r/, [["\\r", nil]], []],
    [/t\t/, [["\\t", nil]], []],
    [/t\x41/, [["\\x", nil]], []],
    # Anchors outside of a bracket class. Dropping `\A` is no safe form: in `a|\Ab` the second
    # branch would then match anywhere
    [/\At/, [["\\A", "^"]], []],
    [/t\z/, [["\\z", "$"]], []],
    [/t\Z/, [["\\Z", "$"]], [["\\Z", "$"]]],
    # Shorthands no engine reads the way Ruby does
    [/t\h/, [["\\h", "[0-9a-fA-F]"]], [["\\h", "[0-9a-fA-F]"]]],
    [/t\H/, [["\\H", "[^0-9a-fA-F]"]], [["\\H", "[^0-9a-fA-F]"]]],
    [/t\R/, [["\\R", nil]], [["\\R", nil]]],
    [/t\X/, [["\\X", nil]], [["\\X", nil]]],
    [/t\G/, [["\\G", nil]], [["\\G", nil]]],
    [/t\K/, [["\\K", nil]], [["\\K", nil]]],
    # Escapes Ruby and both libcs read as the letter itself. RE2/J rejects them anyway
    [quiet.call("t\\E"), [], [["\\E", nil]]],
    [/t\Q/, [], [["\\Q", nil]]],
    [quiet.call("t\\y"), [], [["\\y", nil]]],
    [quiet.call("t\\q"), [], [["\\q", nil]]],
    [/t\g/, [], [["\\g", nil]]],
    [/t\k/, [], [["\\k", nil]]],
    # Property escapes: glibc rejects every one of them, whatever the name. The `/u` on the
    # `\P{L}` row: JRuby compiles an ASCII-only `\P{}` as US-ASCII and rejects the name
    [/t\p{L}/, [["\\p", nil]], [["\\p", nil]]],
    [/t\P{L}/u, [["\\P", nil]], [["\\P", nil]]],
    [/t\p{Lu}/, [["\\p", nil]], [["\\p", nil]]],
    [/t\p{Greek}/, [["\\p", nil]], [["\\p", nil]]],
    [/t\p{^L}/, [["\\p", nil]], [["\\p", nil]]],
    [/t\p{Alnum}a/, [["\\p", nil]], [["\\p", nil]]],
    [/t\p{Digit}a/, [["\\p", nil]], [["\\p", nil]]],
    [/t\p{Word}/, [["\\p", nil]], [["\\p", nil]]],
    [/t\p{Letter}a/, [["\\p", nil]], [["\\p", nil]]],
    [/t\p{alnum}/, [["\\p", nil]], [["\\p", nil]]],
    [/t\p{lu}a/, [["\\p", nil]], [["\\p", nil]]],
    [/t\p{^Digit}/, [["\\p", nil]], [["\\p", nil]]],
    [/t\P{Alpha}/, [["\\P", nil]], [["\\P", nil]]],
    # Backreferences: glibc reads them the way Ruby does, RE2/J rejects them
    [/(a)\1/, [], [["\\1", nil]]],
    [/(a)(b)\2/, [], [["\\2", nil]]],
    [/(a)(a)(a)(a)(a)(a)(a)(a)\8/, [], [["\\8", nil]]],
    # Octal escapes: RE2/J reads them the way Ruby does. glibc has no octal escapes: it reads
    # `\NN` as a backreference and rejects it while the pattern has no group, on both protocols
    [/a\56b/, [["\\56", nil]], [["\\56", nil]]],
    [/(a)\11/, [["\\11", nil]], []],
    [/(a)\12/, [["\\12", nil]], []],
    [/\77/, [["\\77", nil]], [["\\77", nil]]],
    [/\101/, [["\\101", nil]], [["\\101", nil]]],
    [/\1011/, [["\\101", nil]], [["\\101", nil]]],
    [/\618/, [["\\61", nil]], [["\\61", nil]]],
    [/\056/, [["\\0", nil]], []],
    # Shorthands inside a bracket class, where glibc takes the backslash as a member. The safe
    # form of `\D`, `\W` and `\H` depends on the rest of the class, so they have none
    [/tenant-[^\d].*/, [["\\d in []", "0-9"]], []],
    [Regexp.new("[\\d]"), [["\\d in []", "0-9"]], []],
    [Regexp.new("[\\D]"), [["\\D in []", nil]], []],
    [/[a-z0-9]/, [], []],
    [Regexp.new("[\\w-]"), [["\\w in []", "a-zA-Z0-9_"]], []],
    [Regexp.new("[\\W]"), [["\\W in []", nil]], []],
    [Regexp.new("[\\s]"), [["\\s in []", nil]], []],
    [Regexp.new("[\\S]"), [["\\S in []", nil]], []],
    [Regexp.new("[\\h]"), [["\\h in []", "0-9a-fA-F"]], [["\\h in []", "0-9a-fA-F"]]],
    [Regexp.new("[\\H]"), [["\\H in []", nil]], [["\\H in []", nil]]],
    [Regexp.new("[\\b]"), [["\\b in []", nil]], [["\\b in []", nil]]],
    [Regexp.new("[\\n]"), [["\\n in []", nil]], []],
    [Regexp.new("[\\a]"), [["\\a in []", nil]], []],
    [Regexp.new("[\\f]"), [["\\f in []", nil]], []],
    [Regexp.new("[\\r]"), [["\\r in []", nil]], []],
    [Regexp.new("[\\t]"), [["\\t in []", nil]], []],
    [Regexp.new("[\\v]"), [["\\v in []", nil]], []],
    [Regexp.new("[\\0]"), [["\\0 in []", nil]], []],
    [Regexp.new("[\\x41]"), [["\\x in []", nil]], []],
    [Regexp.new("[\\056]"), [["\\0 in []", nil]], []],
    [Regexp.new("[\\01]"), [["\\0 in []", nil]], []],
    # RE2/J reads `\e` in a class as an escape it does not know, unlike outside of one
    [Regexp.new("[\\e]"), [["\\e in []", nil]], [["\\e in []", nil]]],
    # Escapes Ruby reads as the letter itself there: only RE2/J cares
    [quiet.call("[\\A]"), [], [["\\A in []", nil]]],
    [quiet.call("[\\z]"), [], [["\\z in []", nil]]],
    [quiet.call("[\\Z]"), [], [["\\Z in []", nil]]],
    [quiet.call("[\\E]"), [], [["\\E in []", nil]]],
    [quiet.call("[\\R]"), [], [["\\R in []", nil]]],
    [quiet.call("[\\G]"), [], [["\\G in []", nil]]],
    [quiet.call("[\\K]"), [], [["\\K in []", nil]]],
    [quiet.call("[\\X]"), [], [["\\X in []", nil]]],
    [quiet.call("[\\B]"), [], [["\\B in []", nil]]],
    [quiet.call("[\\y]"), [], [["\\y in []", nil]]],
    # RE2/J rejects an escape of one digit inside a bracket class and reads a multi-digit
    # octal the way Ruby does
    [Regexp.new("[\\1]"), [["\\1 in []", nil]], [["\\1 in []", nil]]],
    [Regexp.new("[\\7]"), [["\\7 in []", nil]], [["\\7 in []", nil]]],
    [Regexp.new("[\\11]"), [["\\11 in []", nil]], []],
    [Regexp.new("[\\8]"), [], [["\\8 in []", nil]]],
    [Regexp.new("[\\9]"), [], [["\\9 in []", nil]]],
    # A `]` right after `[` is a member of the class, so the `\d` below is still inside it
    [quiet.call("[]\\d]"), [["\\d in []", "0-9"]], []],
    [Regexp.new("[\\p{L}]"), [["\\p in []", nil]], []],
    [Regexp.new("[\\p{Digit}]a"), [["\\p in []", nil]], [["\\p{Digit} in []", nil]]],
    [Regexp.new("[\\P{Alpha}]a"), [["\\P in []", nil]], [["\\P{Alpha} in []", nil]]],
    [Regexp.new("[\\p{Letter}]a"), [["\\p in []", nil]], [["\\p{Letter} in []", nil]]],
    [Regexp.new("[\\p{alnum}]a"), [["\\p in []", nil]], [["\\p{alnum} in []", nil]]],
    [Regexp.new("[\\p{lu}]a"), [["\\p in []", nil]], [["\\p{lu} in []", nil]]],
    [Regexp.new("[\\p{Lu}]a"), [["\\p in []", nil]], []],
    [Regexp.new("[\\p{Greek}]a"), [["\\p in []", nil]], []],
    [Regexp.new("[\\p{^Digit}]a"), [["\\p in []", nil]], [["\\p{^Digit} in []", nil]]],
    # POSIX classes: glibc rejects its GNU extensions and every negated class
    [/[[:alpha:]]/, [], []],
    [/[[:alpha:]\d]/, [["\\d in []", "0-9"]], []],
    [/[[:word:]]a/, [["[:word:]", nil]], [["[:word:]", nil]]],
    [/[[:ascii:]]a/, [["[:ascii:]", nil]], [["[:ascii:]", nil]]],
    [/[[:^digit:]]a/, [["[:^digit:]", nil]], [["[:^digit:]", nil]]],
    # Dashes and brackets inside a bracket class
    [Regexp.new("[a\\-z]"), [["\\- in []", "put - last in the class"]], []],
    [Regexp.new("[a\\-]"), [], []],
    [quiet.call("[a\\-\\-]"), [], []],
    [Regexp.new("[a\\.]"), [], []],
    [Regexp.new("[a\\_x]"), [], []],
    [Regexp.new("[a\\\\]"), [], []],
    # Groups glibc rejects, on both protocols
    [/(?=a)/, [["(?=", nil]], [["(?=", nil]]],
    [/(?!a)/, [["(?!", nil]], [["(?!", nil]]],
    [/(?<=a)/, [["(?<=", nil]], [["(?<=", nil]]],
    [/(?<!a)/, [["(?<!", nil]], [["(?<!", nil]]],
    [/(?>a)/, [["(?>", nil]], [["(?>", nil]]],
    [/(?:a)/, [["(?:", "(...)"]], [["(?:", "(...)"]]],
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
    [/(?i:a)/, [["(?i)", "spell both cases, e.g. [Aa]"]],
      [["(?i)", "spell both cases, e.g. [Aa]"]]],
    [/(?m:a)/, [["(?m)", nil]], [["(?m)", nil]]],
    [/(?u:a)/, [["(?u)", nil]], [["(?u)", nil]]],
    [/(?x:a)/, [["(?x)", "remove the spaces and comments the flag adds"]],
      [["(?x)", "remove the spaces and comments the flag adds"]]],
    [/(?-mix:a)/, [["(?-mix)", "interpolate Regexp#source instead of the whole regexp"]],
      [["(?-mix)", "interpolate Regexp#source instead of the whole regexp"]]],
    # Only the letters before the `-` are on: Ruby writes `(?i-mx:` for an interpolated `/i`,
    # so it needs the case advice, and `(?-i:` turns the case off, so it needs none
    [/(?i-mx:a)/, [["(?i-mx)", "spell both cases, e.g. [Aa]"]],
      [["(?i-mx)", "spell both cases, e.g. [Aa]"]]],
    [/(?-i:a)/, [["(?-i)", nil]], [["(?-i)", nil]]],
    # Lazy quantifiers after a repetition that requires at least one: neither libc has lazy
    # quantifiers, both read the `?` as a quantifier of its own and make the repetition
    # optional, so they match more topics
    [/a+?b/, [["+?", "+"]], []],
    [/a{1,2}?b/, [["{1,2}?", "{1,2}"]], []],
    [Regexp.new("a{1,}?b"), [["{1,}?", "{1,}"]], []],
    [Regexp.new("a{2,}?b"), [["{2,}?", "{2,}"]], []],
    # `{n}?` with n >= 1: Ruby and both libcs read it as optional, RE2/J as exactly n
    [/a{2}?b/, [], [["{2}?", "(x{2})?"]]],
    # Lazy quantifiers after a repetition that already allowed none: the libcs read them as
    # optional too, which matches the same topics as Ruby, so they are not reported
    [/a*?b/, [], []],
    [/a??b/, [], []],
    [/a{0}?b/, [], []],
    [/a{0,3}?b/, [], []],
    [/a{,3}?b/, [], [["{,3}", "{0,3}"]]],
    # A lazy quantifier whose optionality matches no extra topic: every topic name has a
    # character where `.` needs one, and with the end anchor right after, an optional
    # repetition of the whole source matches the same topics as a mandatory one
    [/.+?/, [], []],
    [/(.+?)/, [], []],
    [/(.)+?/, [], []],
    [/^(.+?)$/, [], []],
    [/foo|.+?/, [], []],
    [/^.+?|foo/, [], []],
    [/(foo|.+?)$/, [], []],
    [/(a|b)+?$/, [], []],
    [/^a+?$|b/, [], []],
    [/.{2,}?/, [["{2,}?", "{2,}"]], []],
    [/.{1,3}?$/, [], []],
    [/(a.){1,3}?$/, [], []],
    [/.{1,3}?(ab)*$/, [["{1,3}?", "{1,3}"]], []],
    [/(a+?){2}$/, [["+?", "+"]], []],
    [/b|a+?$/, [["+?", "+"]], []],
    # The subscription is anchored only at its first branch, so the `^` counts here
    [/b|^a+?$/, [], []],
    [/.+?$/, [], []],
    [/a+?$/, [], []],
    [/.+?b/, [["+?", "+"]], []],
    [/x*a+?$/, [["+?", "+"]], []],
    # A repeat of the group around a lazy quantifier hides its difference, unless something
    # in the group needs a character after it
    [/(a+?)?b/, [], []],
    [/((a+?))?b/, [], []],
    [/(a+?|)b/, [], []],
    [/(a+?|x)?b/, [], []],
    [/((a+?){2})?b/, [["+?", "+"]], []],
    [/(xa+?)?b/, [["+?", "+"]], []],
    # The repeated atom can match nothing, so making it optional changes nothing
    [/(a?){1,2}?b/, [], []],
    [/(a|b*){2,3}?c/, [], []],
    [/(a+?x)*b/, [["+?", "+"]], []],
    [/(a+?)b/, [["+?", "+"]], []],
    # Possessive quantifiers: RE2/J has none of them. The libcs read the marker as a plain
    # repeat of the repeated atom, so an atom that `?` allows once can match many times
    [/a*+b/, [], [["*+", "*"]]],
    [/a++b/, [], [["++", "+"]]],
    [/a?+b/, [["?+", "?"]], [["?+", "?"]]],
    [/a?+.+/, [["?+", "?"]], [["?+", "?"]]],
    [/foo-a?+/, [], [["?+", "?"]]],
    # It repeats without a limit anyway
    [/(a?+)+b/, [], [["?+", "?"]]],
    [/(xa?+)+b/, [["?+", "?"]], [["?+", "?"]]],
    [/(a*)?+b/, [], [["?+", "?"]]],
    [/(a*c)?+b/, [["?+", "?"]], [["?+", "?"]]],
    [/(a)?+b/, [["?+", "?"]], [["?+", "?"]]],
    # `{n}+` and `{n,m}+`: Ruby reads them as a repetition of a repetition, so the safe form
    # keeps that shape
    [/a{2}+b/, [], [["{2}+", "(x{2})+"]]],
    [/a{2,3}+b/, [], [["{2,3}+", "(x{2,3})+"]]],
    # `{,n}`: RE2/J reads it as the text `{,n}` and musl rejects it, glibc reads `{0,n}`
    [/a{,3}b/, [], [["{,3}", "{0,3}"]]],
    [/a{,3}+b/, [], [["{,3}", "{0,3}"], ["{,3}+", "(x{0,3})+"]]],
    # A limit with a leading zero: RE2/J reads the whole operator as text, Ruby and both
    # libcs read the repeat it spells
    [/a{01}b/, [], [["{01}", "{1}"]]],
    [/a{0,02}b/, [], [["{0,02}", "{0,2}"]]],
    [/a{01,}b/, [], [["{01,}", "{1,}"]]],
    [/a{00,}b/, [], [["{00,}", "{0,}"]]],
    [/a{1,00012}b/, [], [["{1,00012}", "{1,12}"]]],
    # Stacked repetitions: RE2/J rejects the nesting. The libcs read two plain operators in a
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
    # A lazy `?` between two repetitions: the libcs make the first one optional, unless the
    # second one allows none anyway and absorbs the difference
    [quiet.call("a+?+b"), [["+?", nil]], [["+?+", nil]]],
    [quiet.call("(a+?{2})?b"), [["+?", nil]], [["+?{2}", nil]]],
    [quiet.call("a+?{2}b"), [["+?", nil]], [["+?{2}", nil]]],
    [quiet.call("a{1,2}?{2,}b"), [["{1,2}?", nil]], [["{1,2}?{2,}", nil]]],
    [quiet.call("a{2,}?{1,2}b"), [["{2,}?", nil]], [["{2,}?{1,2}", nil]]],
    [quiet.call("a+?*b"), [], [["+?*", nil]]],
    [quiet.call("a+??b"), [], [["+??", nil]]],
    [quiet.call("a+?{0,2}b"), [], [["+?{0,2}", nil]]],
    [quiet.call("a*?+b"), [], [["*?+", nil]]],
    # A `{,n}` right after the lazy `?` is text for glibc, text no topic name can hold, so the
    # optional repetition adds no topic there
    [quiet.call("a+?{,2}b"), [], [["{,2}", "{0,2}"]]],
    [/a{0,3}b/, [], []],
    [/a{1,}b/, [], []],
    # Options that never leave Ruby. `/i` changes nothing when no literal letter outside a
    # bracket class stands in the source, `/x` when the source holds no space or comment
    [
      Regexp.new("a", Regexp::IGNORECASE),
      [["/i", "spell both cases, e.g. [Aa]"]],
      [["/i", "spell both cases, e.g. [Aa]"]]
    ],
    [Regexp.new("1*", Regexp::IGNORECASE), [], []],
    [Regexp.new("[a-z]", Regexp::IGNORECASE), [], []],
    [
      Regexp.new("a b", Regexp::EXTENDED),
      [["/x", "remove the spaces and comments the flag adds"]],
      [["/x", "remove the spaces and comments the flag adds"]]
    ],
    [Regexp.new("a", Regexp::EXTENDED), [], []],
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

  describe "on a musl host" do
    subject(:checker) { described_class.new(musl: true) }

    # musl reads the shorthands outside a bracket class the way Ruby does, except `\v`. Every
    # other classic row holds on musl too
    [
      [/\d/, [], []],
      [/\D/, [], []],
      [/t\x41/, [], []],
      [/t\a/, [], []],
      [/t\e/, [], []],
      [/t\f/, [], []],
      [/t\n/, [], []],
      [/t\r/, [], []],
      [/t\t/, [], []],
      [/t\v/, [["\\v", nil]], []],
      [/foo\b/, [], []],
      [/foo\B/, [], []],
      [/(a)\1/, [["\\1", nil]], []],
      [/\12/, [["\\12", nil]], []],
      [/a{,2}/, [["{,2}", "{0,2}"]], []],
      [/t(?:a)/, [["(?:", "(...)"]], []],
      [/t\Z/, [["\\Z", "$"]], []],
      [/t\h/, [["\\h", "[0-9a-fA-F]"]], []],
      [Regexp.new("[\\d]"), [["\\d in []", "0-9"]], []],
      [Regexp.new("[\\e]"), [["\\e in []", nil]], []],
      [Regexp.new("[\\1]"), [["\\1 in []", nil]], []],
      [/[[:word:]]a/, [["[:word:]", nil]], []],
      [/(?=a)/, [["(?=", nil]], []],
      [/a+?b/, [["+?", "+"]], []]
    ].each do |regexp, classic|
      context "when checking #{regexp.inspect}" do
        it "expect to report what the classic protocol reads differently" do
          expect(findings(regexp, :classic)).to eq(classic)
        end
      end
    end
  end

  describe "with the libc of the host" do
    # The only thing that decides which libc an app gets checked against
    {
      "linux-musl" => [],
      "linux-gnu" => [["\\d", "[0-9]"]],
      "darwin25" => [["\\d", "[0-9]"]]
    }.each do |host_os, expected|
      it "expect to follow #{host_os}" do
        stub_const("RbConfig::CONFIG", RbConfig::CONFIG.merge("host_os" => host_os))

        expect(findings(/\d/, :classic)).to eq(expected)
      end
    end
  end

  describe "on a musl host with the consumer protocol" do
    subject(:checker) { described_class.new(musl: true) }

    it "expect to report what musl rejects" do
      expect(findings(/t(?:a)/, :consumer)).to eq([["(?:", "(...)"]])
      expect(findings(/a{,2}b/, :consumer)).to eq([["{,2}", "{0,2}"]])
    end

    it "expect not to report what musl compiles and RE2/J reads the way Ruby does" do
      expect(findings(/\12/, :consumer)).to eq([])
      expect(findings(/\b/, :consumer)).to eq([])
    end
  end

  describe "in a trailing run of atoms that can match nothing" do
    # The subscription has no end anchor, so a difference inside a trailing run of atoms that
    # can all match nothing matches the same topics on the classic engines. The consumer
    # protocol gets no such pass: RE2/J rejects a rejected construct at any position
    it "expect to stay silent on a shorthand only the tail reads differently" do
      expect(findings(/foo-\d*/, :classic)).to eq([])
      expect(findings(/foo-\d*?/, :classic)).to eq([])
    end

    it "expect to report when the end anchor settles the tail" do
      expect(findings(/orders-\d*$/, :classic)).to eq([["\\d", "[0-9]"]])
    end

    it "expect to report when an atom after it needs a character" do
      expect(findings(/a\d*b/, :classic)).to eq([["\\d", "[0-9]"]])
      expect(findings(/x*\d{2}/, :classic)).to eq([["\\d", "[0-9]"]])
    end

    it "expect to report a rejected construct in the tail" do
      expect(findings(/foo-(?=a)*/, :classic)).to eq([["(?=", nil]])
      expect(findings(/foo-\12*/, :classic)).to eq([["\\12", nil]])
    end

    it "expect to stay silent in any group that can end the source" do
      [
        /(foo\d*|bar)/,
        /foo-(\d*|a)/,
        /foo(|-\d+)/,
        /foo(-\d+)?/,
        /(foo\d*)+/,
        /((foo\d*))/,
        /foo\d{2}?/
      ].each { |regexp| expect(findings(regexp, :classic)).to eq([]) }
    end

    it "expect to report when something has to follow the group" do
      [
        /(foo\d*|bar)x/,
        /foo\d*x?b/,
        /(foo\d*){2}/,
        /(foo\d*)$/,
        /foo(-\d+)?x/,
        /foo(-\d{2}){1,2}/
      ].each { |regexp| expect(findings(regexp, :classic)).to eq([["\\d", "[0-9]"]]) }
    end

    it "expect to stay silent on what a shorter branch already matches" do
      [
        /(foo|foo\d+)/,
        /(foo\d+|foo)/,
        /(foo|foobar\d)/,
        /(foo|bar|foo\d|bar\d)/,
        /bar|foo|foo\d+/
      ].each { |regexp| expect(findings(regexp, :classic)).to eq([]) }
    end

    it "expect to report what no shorter branch matches" do
      [
        # The first branch is the only one the subscription anchors
        /foo|foo\d+/,
        /(foo|foo\d)x/,
        /(foo|foo*\d+)/,
        /(foo|\dfoo)/,
        /(foo\d|foo\d)/
      ].each { |regexp| expect(findings(regexp, :classic)).to eq([["\\d", "[0-9]"]]) }
    end

    it "expect to stay silent when a branch matches every topic" do
      [/\da|x*/, /\da|./, /\da|x?.y?/, /\da|.*$/, /\da|^x*/].each do |regexp|
        expect(findings(regexp, :classic)).to eq([])
      end
    end

    it "expect to report when no branch matches every topic" do
      [/\da|.$/, /\da|x*$/, /\da|.{2}/, /\da|.x/, /\da|(.x)/, /\da|x?+./].each do |regexp|
        expect(findings(regexp, :classic)).to include(["\\d", "[0-9]"])
      end
    end

    it "expect to stay silent next to an atom that matches any run of characters" do
      [/foo.*\d*$/, /a\d*.*b/, /a.*x*\d*b/, /a(.*)\d*b/, /a(.)+\d*b/, /a.{2,}\d*b/, /a.{1,3}+\d*b/].each do |regexp|
        expect(findings(regexp, :classic)).to eq([])
      end
    end

    it "expect to report what such an atom does not cover" do
      [/a.*\db/, /a.*x\d*b/, /a\d*(x.+)b/, /a.?\d*b/, /a(.*){2}x\d*b/, /a.{1,3}\d*b/].each do |regexp|
        expect(findings(regexp, :classic)).to eq([["\\d", "[0-9]"]])
      end
    end

    it "expect to forget only the letters of the tail in a group" do
      expect(findings(/1(a*|2)/i, :classic)).to eq([])
      expect(findings(/1(a|2)/i, :classic)).to eq([["/i", "spell both cases, e.g. [Aa]"]])
      expect(findings(/1a?/i, :classic)).to eq([])
      expect(findings(/ab?/i, :classic)).to eq([["/i", "spell both cases, e.g. [Aa]"]])
    end

    it "expect to report on the consumer protocol anyway" do
      expect(findings(/foo-\d*/, :consumer)).to eq([])
      expect(findings(/foo-\h*/, :consumer)).to eq([["\\h", "[0-9a-fA-F]"]])
    end

    it "expect to settle the tail of a branch at a top-level alternation" do
      expect(findings(/a\d*|x/, :classic)).to eq([])
      expect(findings(/x|a\d*b/, :classic)).to eq([["\\d", "[0-9]"]])
    end

    it "expect to keep what the earlier branches reported" do
      expect(findings(/\d|a\h*|x/, :classic)).to eq([["\\d", "[0-9]"]])
      expect(findings(/\d|a\h*/, :classic)).to eq([["\\d", "[0-9]"]])
    end

    it "expect to forget the letters of the tail of each branch" do
      expect(findings(/1a*|2b*/i, :classic)).to eq([])
      expect(findings(/1a|2b*/i, :classic)).to eq([["/i", "spell both cases, e.g. [Aa]"]])
    end

    it "expect not to take an alternation inside a group for a top-level one" do
      expect(findings(/(a\d*|x)b/, :classic)).to eq([["\\d", "[0-9]"]])
      expect(findings(/(?:a\d*|x)b/, :classic)).to eq([["(?:", "(...)"], ["\\d", "[0-9]"]])
      expect(findings(/(a)?(?(1)b\d*|x)c/, :classic)).to eq([["(?(", nil], ["\\d", "[0-9]"]])
    end

    it "expect to settle the branch after syntax that leaves no group open" do
      expect(findings(/(?m)a\d*|x/, :classic)).to eq([["(?m)", nil]])
      expect(findings(/(?#c)a\d*|x/, :classic)).to eq([["(?#", "remove the comment"]])
    end
  end

  describe "with a repeated group" do
    # Each opening of a group has to be matched with its own closing, otherwise the repeat has no
    # start of the group to work with
    %i[classic consumer].each do |protocol|
      it "expect to report a group that captures nothing on the #{protocol} protocol" do
        expect(findings(/orders(?:-[0-9]*)?/, protocol)).to eq([["(?:", "(...)"]])
        expect(findings(/a*(?:b)*/, protocol)).to eq([["(?:", "(...)"]])
        expect(findings(/(a(?:b)*)*/, protocol)).to eq([["(?:", "(...)"]])
        expect(findings(/a*(?i:1)*/, protocol)).to eq([["(?i)", "spell both cases, e.g. [Aa]"]])
        expect(findings(/a*(?=b)*/, protocol)).to eq([["(?=", nil]])
        expect(findings(/a*(?<n>b)*/, protocol)).to eq([["(?<name>", "(...)"]])
        expect(findings(/(a)?(?(1)b|d)*/, protocol)).to eq([["(?(", nil]])
      end

      it "expect not to fail on a closing with no opening on the #{protocol} protocol" do
        expect(findings(unopened, protocol)).to eq([])
      end
    end

    # Ruby nests the bracket classes here and the checker does not
    let(:unopened) do
      verbose = $VERBOSE
      $VERBOSE = nil

      Regexp.new("[[a]*)*b]")
    ensure
      $VERBOSE = verbose
    end

    it "expect to keep what stands before the group" do
      expect(findings(/a+?b(c{1,2}?)?d/, :classic)).to eq([["+?", "+"]])
      expect(findings(/a+?(c{1,2}?)?d/, :classic)).to eq([["+?", "+"]])
    end
  end

  describe "#call" do
    %w[
      Alnum Alpha Blank Cntrl Digit Graph Lower Print Punct Space Upper XDigit Word ASCII
    ].each do |name|
      it "expect to report the #{name} property in a class on the consumer protocol" do
        expect(findings(Regexp.new("[\\p{#{name}}]"), :consumer)).to eq(
          [["\\p{#{name}} in []", nil]]
        )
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
