{ config, lib, pkgs, ... }:

# notmuch + afew around offlineimap.
#
# Flow (see offlineimap.nix):
#   1. ExecStartPre:  notmuch new
#        pre-new  -> afew --move-mails (deleted -> Trash), then
#                    notmuch-label-sync (labelSync tags -> folders)
#        post-new -> afew --tag --new + inbox/archive sync
#   2. ExecStart:     offlineimap      (pushes the moves, pulls new mail)
#   3. ExecStartPost: notmuch new      (index new mail, same hooks)
#
# Tags expected by ~/.emacs.d/lisp/mail/notmuch-config/notmuch-config.el:
#   - archive (`a`) = "-inbox +archive": INBOX mail without `inbox` is moved
#     to Archive by pre-new (labelSync), before post-new's resync could
#     re-add the tag; `archive` keeps it from being re-inboxed meanwhile.
#     Only `inbox` drives the move; `+archive` just shows up right away.
#   - The "archive" tag mirrors fastmail/Archive both ways.
#   - delete  (`d`) = "+deleted -inbox": moved to Trash from any folder
#     except Sent/Drafts.
#   - The "inbox" tag mirrors fastmail/INBOX both ways, so moves made on the
#     server (web, phone) show up after the next sync.
#   - Server-side (Sieve) folders become the tags in `folderTags` below.
let
  afew = "${pkgs.afew}/bin/afew";
  F = "fastmail";
  inbox = "${F}/INBOX";
  archive = "${F}/Archive";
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

  # Folders whose mail gets `tag` from folderTags, e.g. corpo -> corpo*.
  familyOf = tag: lib.filter (f: lib.elem tag folderTags.${f}) (lib.attrNames folderTags);
  folderQuery = folders:
    "(" + lib.concatMapStringsSep " OR " (f: ''folder:"${f}"'') folders + ")";

  # Tags pushed to Fastmail as labels. Fastmail dedups an uploaded copy into
  # the same email, so a copy in a folder = that label, and deleting the
  # copy removes just the label (tested 2026-12-31).
  #   tag added locally   -> copy into `folder` (unless already in `family`);
  #                          `unarchive` also drops the Archive copy.
  #   tag removed locally -> delete the copies in `family`;
  #                          `archiveOnRemove` also adds an Archive copy
  #                          (archiving; replaces afew's MailMover rule,
  #                          which duplicated mail already in Archive).
  # A folder the message is already in is never copied into again.
  # A message never loses its last copy: it goes to Archive instead.
  # Deletes wait until a kept copy has synced (a sync later), so the new
  # server copy exists before the old one is removed.
  # The reverse (labels changed on the server) is the folder -> tag
  # mirroring in post-new.
  labelSync = [
    { tag = "inbox";    folder = inbox;                  family = [ inbox ];
      unarchive = true;  archiveOnRemove = true; }
    { tag = "corpo";    folder = "${F}/corpo";           family = familyOf "corpo";
      unarchive = false; archiveOnRemove = false; }
    { tag = "tracking"; folder = "${F}/important.tracking"; family = familyOf "tracking";
      unarchive = false; archiveOnRemove = false; }
    { tag = "homelab";  folder = "${F}/important.HomeLab";  family = familyOf "homelab";
      unarchive = false; archiveOnRemove = false; }
  ];
  # inbox already has its own (archive-aware) mirroring lines in post-new.
  mirroredLabels = lib.filter (l: l.tag != "inbox") labelSync;

  # The script lives in notmuch-label-sync.py (usage there); it reads the
  # rules above from this JSON file.
  labelSyncConfig = pkgs.writeText "notmuch-label-sync.json" (builtins.toJSON {
    notmuch = "${pkgs.notmuch}/bin/notmuch";
    inherit archive;
    labels = labelSync;
  });
  labelSyncBin = pkgs.writers.writePython3Bin "notmuch-label-sync"
    { flakeIgnore = [ "E501" ]; }
    (builtins.replaceStrings [ "@config@" ] [ "${labelSyncConfig}" ]
      (builtins.readFile ./notmuch-label-sync.py));

  # Every synced folder that `d` should move to Trash from.
  trashable = [ inbox "${F}/Archive" "${F}/Experimental" "${F}/Experimental2" ]
    ++ lib.filter (f: !(lib.elem f [ "${F}/Sent" "${F}/Drafts" "${F}/Trash" ]))
         (lib.attrNames folderTags);
in
{
  # On PATH for manual runs: `notmuch-label-sync -n`.
  home.packages = [ labelSyncBin ];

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
      # Then push tag-driven labels (see labelSync); its exit status is the
      # hook's, so a refusal aborts `notmuch new` before post-new could
      # undo the tags.
      preNew = ''
        ${afew} --move-mails --notmuch-args=--no-hooks
        ${labelSyncBin}/bin/notmuch-label-sync
      '';

      postNew = ''
        ${afew} --tag --new

        # Keep inbox/archive in sync with the INBOX/Archive folders, so
        # moves done server-side are reflected locally. Safe because
        # pre-new has already turned local tag changes into folder moves.
        # Archive lines go first: mail moved from Archive back to INBOX
        # must lose `archive` before the +inbox line checks for it.
        # The other labelSync tags (corpo, tracking, homelab) mirror
        # their folders too.
        notmuch tag --batch <<'EOF'
        ${lib.concatMapStrings (l: ''
          +${l.tag} -- ${folderQuery l.family} AND NOT tag:${l.tag}
          -${l.tag} -- tag:${l.tag} AND NOT ${folderQuery l.family}
        '') mirroredLabels}+archive -- folder:"${archive}" AND NOT tag:archive
        -archive -- tag:archive AND NOT folder:"${archive}"
        -inbox -- tag:inbox AND NOT folder:"${inbox}"
        +inbox -- folder:"${inbox}" AND NOT tag:inbox AND NOT tag:deleted AND NOT tag:archive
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
      # Only deletes here: archiving (INBOX -> Archive) is done by
      # notmuch-label-sync, which won't duplicate mail already in Archive.
      ${lib.concatMapStringsSep "\n" (f: "${f} = 'tag:deleted':${F}/Trash")
          trashable}
    '';
  };
}
