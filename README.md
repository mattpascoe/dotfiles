# Dotfiles

A way to keep track of my common dotfile settings.
These days I'm primarily on Mac but this is intended to work on linux as well.

# Install
These steps assume a factory default state or initial setup of these scripts
You can run the setup script multiple times without issue (short of it resetting some settings).
It will attempt to upgrade and set the settings as defined in this repo.

If you are not me and you are crazy, you can run one of the following to get started.
```
curl -fsSL https://raw.githubusercontent.com/mattpascoe/dotfiles/master/dot.sh | bash
curl -fsSL dotfiles.opennetadmin.com | bash
wget https://raw.githubusercontent.com/mattpascoe/dotfiles/master/dot.sh -O- | bash
wget dotfiles.opennetadmin.com -O- | bash
```

or

```
git clone https://github.com/mattpascoe/dotfiles.git ~/dotfiles
~/dotfiles/dot.sh
```

On a basic Arch install you first need to run:
```
pacman -Syu wget sudo
```

When `dot.sh` is run, it will determine the Platform and Role of the system through
various means. It will then apply configuration in the following order:
* The `Platform` definition. Basically the basic OS specific configuration
* The `COMMON.sh` profile
* Then anything defined by the selected `Role`.

# Platform
A Platform is simply just the high level OS environment type.  Linux or Mac or Windows for example.
This is determined by uname -s and other attributes within /etc/os-release for example.

Not much is done here usually. It just makes sure certain low level things are done like pacakge management setup.

# Roles and Profiles
In a similar way to the puppet roles and profiles pattern, I have used a similar structure.

A role is a collection of profiles. It allows you to with a single definition, combine multiple
other profile scripts together to complete a setup.
If you do not specify a role, the DEFAULT role will be used. This default role
basically sets the lowest common denominator for the platform and a few base settings.

There is a `promptme` role that will just ask you if you want to install each available profile option.

Typically a role is going to be a specific set of profiles to accoplish a specific
setup. A role could have other actions defined in it but SHOULD just call the list of other
profiles.

Once a role is selected on the box, that role will be stored in `~/.dotfile_role`
and used for subsequent runs. You can either delete this file to have the setup script
prompt you again for a role or you can specify a role in the ENV when you invoke the script.
`./dot.sh -r myrole` for example.

A profile is a single script that defines a set of commands to be executed. It is
intended to encompass a single installation and configuration task.

While a profile is simply just a bash script that could do anything, you should limit
its scope to just one program or application install and configuration definition.

A profile is one shell script for one task. It might install with the system package manager, an upstream installer, or both depending on the OS. It might also link config or start a service if that tool needs it. There is no profile type to pick. Write the script the situation needs. The only convention is a shebang, a one-line description on line 2, and keeping the script to that one task. Roles are lists of those scripts, not a class system. Shared setup that is not one tool, such as base packages, stays in `COMMON.sh` or the role.

You can invoke a single profile with `./dot.sh -p myprofile`

# Status
By default if you just run `dot` it will execute with no arguments to print a full status output. This is basically the command I use most.

## status-short
Provides a one line status for use primarily by `dot report`.
The package count comes from the local package database and does not refresh indexes.

```
dot status-short
hostname=host.example.com platform=Mac role=desktop branch=master commit=179836d upgradeable=3
```

Fields are the FQDN, platform, cached role, branch, short commit, and upgradeable package count.
A missing value is `-`. If the package manager cannot be queried, the count is `?`.

## Report
Run this from the machine whose SSH config defines the hosts you want to check.
A host is included when its `Host` block has `SetEnv DOTFILE_REPORT=true`.
The first name on that `Host` line is what gets used for the report, so put the alias you
`ssh` to first. User, identity file, and the rest of the block stay normal SSH config.

`~/.ssh/config` is read, along with any `Include` files it names.

```
Host myhost
  User mpascoe
  IdentityFile ~/.ssh/somekey
  SetEnv DOTFILE_REPORT=true
```

Do not put that `SetEnv` on a wildcard block such as `Host *`. That pattern is not a host you can connect to.

The report will compare other hosts to the commit currently checked out on the host that runs `dot report`,
but only when this repo is not behind `origin`. If upstream changes are available, comparison
is skipped and it tells you to `pull` first.

Hosts are checked in parallel, and each host is printed when its check finishes.
A host that does not finish within 20 seconds is reported as timed out so it does not hold up the output.
Non-interactive SSH does not expand the `dot` alias, so the remote command is `bash "$HOME/dotfiles/dot.sh" status-short`.
Report SSH does not open port forwards from your SSH config.

```
Checking 3 host(s) against commit 179836d
  Host              Platform  Role        Commit          Uptime  Status
✔ srv1.example.com  Linux     web-server  master@179836d  4 days  pkgs up to date
● mac1.example.com  Mac       desktop     master@179836d  12 days 3 pkg upgrades
✖ nas.example.com   Linux     storage     dev@a41c09e     1 day   12 pkg upgrades
```

`✔` means the commit matches and nothing is upgradeable.
`●` means the commit matches, but packages are waiting. Package count underlined for emphasis.
`✖` means the commit differs, or the host could not be reached. CommitID underlined for emphasis.

## MISC MAC info
The following is a list of 'crap I do' to a new mac, maybe one day this is a set of 'default' plist settings.

* enable internet accounts
	* iCloud - contacts, cal, reminder, safari, keychain, fmm
	* google - contacts, cal, notes
	* exchange? mail, contacts, cal, reminder, notes
* general setting
	* allow handoff.. decide per instance
* copy .ssh dir from previous box (to get keys, config is in this repo)
  * rsync -avh "10.1.1.206:.ssh" ~/
* copy .gnupg dir from previous box
  * rsync -avh "10.1.1.206:.gnupg" ~/
* rsync /data from a previous box (remove the n option as needed)
  * sudo rsync -avzn mdp@10.1.1.206:/data/ /data
  * do it several times to ensure all is copied, I noticed some files didnt move????

# Unraid support
The setup script will try and detect if it is being run on an unraid box.
It expects that you have a share called 'local' that will be used to store
files used by the local root user.

This local share is likely going to be hidden and not actually on the network.

It is also assumed that you have the NerdTools plugin installed and that the
fzf, zsh packages have been installed.

Unraid will run from /boot/config so if there are any changes to vimrc, zshrc or
shell-common, you will need to run `dot.sh` again.

# Hyprland
It looks cool. Tiling is nice. So far its too new to be common. I'm going to
let it go for awhile and check later.  Right now Gnome is common, simple and predictable.
For my needs I'm not trying to get fancy anyway. I just use Kanata to jump between apps
on a single window in mostly full screen. Then if I really want to fall back to a window
Gnome will just be there and I dont have to fight things. But Gnome, stop with your angst
as well!

# NIX
I'm exploring it. TBD how it fits in here.

UPDATE:
My current position is that NIX is too painful a syntax and the ecosystem seems ANGSTY.
I do like it as a package manager instead of brew. For now I'll stick to JUST packages.

I've decided to go back to brew and ditch NIX. While in principal it was interesting,
and I liked the ability to roll back and run apps to try them without installing them,
I can do that with a VM in a similar way.  For my needs that will work fine.

I'm not impressed with how this ecosystem conducts itself and its not worth my time.

# Ideas to find a home for
Interesting zsh 'global' alias option

     alias -g H='| head'  # git log H will show only the first 10 lines of the log

Also I have a "tools" method for shell functions. Look at shell-common and the __tools* functions.
