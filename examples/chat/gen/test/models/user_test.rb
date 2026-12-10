# The User model's address check and its guarded writes (cybertrain
# generate authentication).


class UserTest < ActiveSupport::TestCase
  # User.email_address_format?: one address, whatever the mail
  # standards allow beyond that.
  def test_an_address_is_one_address__one____nothing_around_it_that_splits_it; begin
    ["ann@example.com", "ann+news@example.com", "ann.lee+news@mail.example.co.jp", "a@b", "o'brien@example.com"].each do |address|
      assert User.email_address_format?(address), address
    end
    ["", "ann", "@example.com", "ann@", "a@b@example.com", "ann@example.com,eve@evil.example",
     "ann@example.com eve@evil.example", "ann @example.com", "<ann@example.com>", "Ann <ann@example.com>",
     "ann@example.com\n", "ann@exa\tmple.com", "\"ann lee\"@example.com",
     "ann@example.com\u00A0", "ann\u3000@example.com", "ann\u0085@example.com", "ann@exa\u2028mple.com",
     "ann;x@example.com", "ann(x)@example.com", "ann@[example].com", "ann:x@example.com"].each do |address|
      refute User.email_address_format?(address), address
    end
  end; nil; end

  # An address saved before the check existed (an older release's) is
  # not checked again: its owner can still reset the password.
  def test_an_address_saved_before_the_format_check_still_saves; begin
    user = users(:one)
    user.update_columns(email_address: "one@example.com,old@example.com")
    kept = User.find(user.id)
    kept.password = "an0ther-s3cr3t"
    assert kept.save
    kept.email_address = "one@example.com,new@example.com"
    refute kept.save
    assert_includes kept.errors.full_messages, "Email address is invalid"
  end; nil; end

  # User#authenticate's rehash (the cost raised since the fixture's
  # digest was made) writes password_digest alone, over the digest it
  # verified.
  def test_a_rehash_writes_the_new_digest_and_nothing_else_of_the_row; begin
    user = User.find(users(:one).id)
    digest = user.password_digest
    begin
      Cybertrain::Password.iterations = Cybertrain::Password::TEST_ITERATIONS + 1
      # A change made on the record and not saved stays unsaved.
      user.failed_attempts = 3
      assert user.authenticate("password")
      kept = User.find(user.id)
      refute kept.password_digest == digest
      assert_equal kept.password_digest, user.password_digest
      refute Cybertrain::Password.needs_rehash?(kept.password_digest)
      assert_equal 0, kept.failed_attempts
    ensure
      Cybertrain::Password.iterations = Cybertrain::Password::TEST_ITERATIONS
    end
  end; nil; end

  # A password reset saved while a sign-in verified the old password
  # (the record loaded before it): the rehash does not bring the old
  # password back, and the sign-in is checked against the new digest.
  def test_a_rehash_does_not_overwrite_a_password_reset_saved_during_the_check; begin
    signing_in = User.find(users(:one).id)
    reset = User.find(signing_in.id)
    reset.password = "an0ther-s3cr3t"
    reset.password_confirmation = "an0ther-s3cr3t"
    assert reset.save
    begin
      Cybertrain::Password.iterations = Cybertrain::Password::TEST_ITERATIONS + 1
      refute signing_in.authenticate("password")
      assert_equal reset.password_digest, User.find(signing_in.id).password_digest
      assert_equal reset.password_digest, signing_in.password_digest
      refute User.find(signing_in.id).authenticate("password")
      assert User.find(signing_in.id).authenticate("an0ther-s3cr3t")
    ensure
      Cybertrain::Password.iterations = Cybertrain::Password::TEST_ITERATIONS
    end
    # The row's new digest is of the same password (another sign-in's
    # rehash came first): the sign-in passes, and writes nothing.
    again = User.find(signing_in.id)
    again.password = "an0ther-s3cr3t"
    assert again.save
    behind = User.find(signing_in.id)
    begin
      Cybertrain::Password.iterations = Cybertrain::Password::TEST_ITERATIONS + 1
      ahead = User.find(signing_in.id)
      assert ahead.authenticate("an0ther-s3cr3t")
      refute ahead.password_digest == behind.password_digest
      assert behind.authenticate("an0ther-s3cr3t")
      assert_equal ahead.password_digest, behind.password_digest
      assert_equal ahead.password_digest, User.find(signing_in.id).password_digest
    ensure
      Cybertrain::Password.iterations = Cybertrain::Password::TEST_ITERATIONS
    end
  end; nil; end

  # The account page's save (AccountsController#update): refused, with
  # no error, when the row's digest is no longer the one verified.
  def test_an_account_change_saved_over_a_password_reset_made_meanwhile_is_refused; begin
    ann = User.find(users(:one).id)
    verified = ann.password_digest
    reset = User.find(ann.id)
    reset.password = "an0ther-s3cr3t"
    reset.password_confirmation = "an0ther-s3cr3t"
    assert reset.save
    ann.failed_attempts = 3
    refute ann.save_unless_password_changed(verified)
    assert ann.errors.empty?
    kept = User.find(ann.id)
    assert_equal reset.password_digest, kept.password_digest
    assert_equal 0, kept.failed_attempts
    # Over the digest it verified, it saves.
    ann = User.find(ann.id)
    ann.failed_attempts = 3
    assert ann.save_unless_password_changed(ann.password_digest)
    assert_equal 3, User.find(ann.id).failed_attempts
    # Invalid: false, with the errors.
    ann.email_address = ""
    refute ann.save_unless_password_changed(ann.password_digest)
    refute ann.errors.empty?
  end; nil; end
end
# Generated by `spin run gen` from test/models/user_test.rb. Do not edit.
