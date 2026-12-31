{ config, lib, pkgs, ... }:

# notmuch + afew around offlineimap.
#
# Flow (see offlineimap.nix):
#   1. ExecStartPre:  notmuch new
#        pre-new  -> afew --move-mails  (tag changes become folder moves)
#        post-new -> afew --tag --new + inbox/archive sync
#   2. ExecStart:     offlineimap      (pushes the moves, pulls new mail)
#   3. ExecStartPost: notmuch new      (index new mail, same hooks)
#
# Tags expected by ~/.emacs.d/lisp/mail/notmuch-config/notmuch-config.el:
#   - archive (`a`) = "-inbox +archive": INBOX mail without `inbox` is moved
#     to Archive; `archive` is dropped once the file has left INBOX.
#   - delete  (`d`) = "+deleted -inbox": moved to Trash from any folder
#     except Sent/Drafts.
#   - The "inbox" tag mirrors fastmail/INBOX both ways, so moves made on the
#     server (web, phone) show up after the next sync.
#   - Server-side (Sieve) folders become the tags in `folderTags` below.
let
  afew = "${pkgs.afew}/bin/afew";
  F = "fastmail";
  inbox = "${F}/INBOX";
  L = "${F}/Unnecessary.mailing_lists";

  # Folder (relative to the maildir root) -> tags added to new mail in it.
  folderTags = {
    "${F}/Sent"                      = [ "sent" "-inbox" "-unread" ];
    "${F}/Drafts"                    = [ "draft" ];
    "${F}/Trash"                     = [ "deleted" "-inbox" ];
    "${F}/important"                 = [ "important" ];
    "${F}/important.Development"     = [ "important" "dev" ];
    "${F}/important.Puppet"          = [ "important" "puppet" ];
    "${F}/important.VIPs"            = [ "important" "vip" ];
    "${F}/important.unsorted"        = [ "important" "unsorted" ];
    "${F}/important.tracking"        = [ "important" "tracking" ];
    "${F}/important.tracking.receipts" = [ "important" "tracking" "receipts" ];
    "${F}/important.HomeLab"         = [ "important" "homelab" ];
    "${F}/important.Bank"            = [ "important" "bank" ];
    "${F}/important.notifications"   = [ "important" "notifications" ];
    "${F}/corpo"                     = [ "corpo" ];
    "${F}/corpo.angi"                = [ "corpo" "corpo/angi" ];
    "${F}/corpo.rewards"             = [ "corpo" "corpo/rewards" ];
    "${F}/corpo.Sonata"              = [ "corpo" "corpo/sonata" ];
    "${L}"                           = [ "lists" ];
    "${L}.emacs"                     = [ "lists" "lists/emacs" ];
    "${L}.emacs.emacs-devel"         = [ "lists" "lists/emacs-devel" ];
    "${L}.emacs.emacs-devel.kept"    = [ "lists" "lists/emacs-devel" "kept" ];
    "${L}.emacs.emacs-orgmode"       = [ "lists" "lists/emacs-orgmode" ];
    "${L}.emacs.bug-gnu-emacs"       = [ "lists" "lists/bug-gnu-emacs" ];
    "${L}.emacs.help-gnu-emacs"      = [ "lists" "lists/help-gnu-emacs" ];
    "${L}.emacs.notmuch"             = [ "lists" "lists/notmuch" ];
    "${L}.linux-kernel"              = [ "lists" "lists/linux-kernel" ];
  };

  toAfewTag = t: if lib.hasPrefix "-" t then t else "+${t}";

  folderFilters = lib.concatImapStringsSep "\n" (i: folder: ''
    [Filter.${toString i}]
    message = Folder ${folder}
    query = folder:"${folder}"
    tags = ${lib.concatMapStringsSep ";" toAfewTag folderTags.${folder}}
  '') (lib.attrNames folderTags);

  # Every synced folder that `d` should move to Trash from.
  trashable = [ inbox "${F}/Archive" "${F}/Experimental" "${F}/Experimental2" ]
    ++ lib.filter (f: !(lib.elem f [ "${F}/Sent" "${F}/Drafts" "${F}/Trash" ]))
         (lib.attrNames folderTags);
in
{
  accounts.email.maildirBasePath = ".mail";
  accounts.email.accounts.fastmail.notmuch.enable = true;

  programs.notmuch = {
    enable = true;
    new.tags = [ "new" ];
    # Make sure the hooks below are used no matter which config layout
    # notmuch decides it is in.
    extraConfig.database.hook_dir = "${config.xdg.configHome}/notmuch/default/hooks";
    # Carried over from the old hand-written ~/.notmuch-config; used for
    # reply From: selection and afew's ArchiveSentMailsFilter.
    extraConfig.user = {
      primary_email = "me@mail.pestctrl.io";
      other_email = lib.concatStringsSep ";" [
        "dev@mail.pestctrl.io"
        "accounts@mail.pestctrl.io"
        "bensonchu@fastmail.com"
        "bensonchu457@fastmail.com"
        "bensonchu457@gmail.com"
        "computerbc@fastmail.com"
        "chuan.chu01@fastmail.com"
        "julie.chu01@fastmail.com"
      ];
    };

    # Named queries mirroring the Fastmail saved searches; use them as
    # `query:<name>` (notmuch-emacs saved searches, CLI, ...).
    # Fastmail `in:X` = folder:X exactly (folders are labels there, so a
    # message can be in INBOX and important.VIPs at once); `in:X/*` = any
    # *synced* subfolder of X.
    extraConfig.query =
      let
        inbox' = "tag:inbox";
        f = name: ''folder:"${F}/${name}"'';
        anyImportant = "folder:/^${F}.important[.]/";
      in {
        inbox-main = lib.concatStringsSep " AND " [
          inbox'
          "NOT ${f "corpo"}"
          "(NOT ${anyImportant} OR ${f "important.HomeLab"} OR ${f "important.VIPs"} OR ${f "important.Development"})"
        ];
        inbox-bank          = "${inbox'} AND ${f "important.Bank"}";
        inbox-corpo         = "${inbox'} AND ${f "corpo"} AND NOT ${f "important.tracking"}";
        inbox-notifications = "${inbox'} AND ${f "important.notifications"}";
        inbox-tracking      = "${inbox'} AND ${f "important.tracking"}";
      };

    hooks = {
      # afew runs `notmuch new` itself after moving; --no-hooks prevents
      # recursing back into this hook.
      preNew = ''
        ${afew} --move-mails --notmuch-args=--no-hooks
      '';

      postNew = ''
        ${afew} --tag --new

        # Keep inbox/archive in sync with the folders, so moves done
        # server-side are reflected locally. Safe because pre-new has
        # already turned local tag changes into folder moves.
        notmuch tag --batch <<'EOF'
        -inbox -- tag:inbox AND NOT folder:"${inbox}"
        +inbox -- folder:"${inbox}" AND NOT tag:inbox AND NOT tag:deleted AND NOT tag:archive
        -archive -- tag:archive AND NOT folder:"${inbox}"
        EOF
      '';
    };
  };

  programs.afew = {
    enable = true;
    extraConfig = ''
      [SpamFilter]
      [KillThreadsFilter]
      [ArchiveSentMailsFilter]
      sent_tag = sent

      # Server-side folders -> tags (see folderTags in notmuch.nix).
      ${folderFilters}

      # No ListMailsFilter: real lists are tagged by folder above, and
      # List-Id is set by most bulk senders too (Google Store, SparkPost,
      # ...), which would tag them `lists` and hide them from unread views.
      # [ListMailsFilter]

      [Filter.100]
      message = GitHub notifications
      query = from:notifications@github.com
      tags = +github

      # Done tagging; inbox is assigned by folder in the post-new hook.
      [Filter.0]
      message = Clear new tag
      query = tag:new
      tags = -new

      [MailMover]
      folders = ${lib.concatStringsSep " " trashable}
      # No rename needed: offlineimap tags filenames with FMD5=<folder hash>,
      # so a moved file is seen as foreign, uploaded, and renamed by it.
      rename = False
      # Rules must be disjoint: afew copies a message once per matching rule.
      ${inbox} = 'tag:deleted':${F}/Trash 'NOT tag:inbox AND NOT tag:deleted':${F}/Archive
      ${lib.concatMapStringsSep "\n" (f: "${f} = 'tag:deleted':${F}/Trash")
          (lib.remove inbox trashable)}
    '';
  };
}
