#! /bin/sh
# Usage: install.sh [-n] [-N]
#   -n  Dry run: print the install steps instead of running them.
#   -N  Do not update ~/.profile-repo itself; install it as checked out.
#       For callers that manage that checkout themselves, such as Ansible.
#       Private local.d repos are still updated.

D=
NO_SELF_UPDATE=
while getopts nN flag; do
	case "${flag}" in
	n) D='echo' ;;
	N) NO_SELF_UPDATE=1 ;;
	*)
		echo "Usage: install.sh [-n] [-N]" >&2
		exit 64
		;;
	esac
done
export D

cd ~ || exit
REPO=.profile-repo
PROFILE_REPO="${HOME}/${REPO:?}"
export PROFILE_REPO
${D} chmod 0700 "${PROFILE_REPO}"
. "${PROFILE_REPO}/libexec/install-lib.sh"

# update.sh runs the git_update from the checkout as it was before fetching.
# If that was not this checkout's revision of git_update, update again with
# this one so a single update-profile run lands on the latest default branch.
# Skipped for -n and -N.
case "${D:+set}${NO_SELF_UPDATE:+set}" in
*set*) ;;
*)
	case "${PROFILE_GIT_UPDATE_REVISION:-none}" in
	"${GIT_UPDATE_REVISION:?}") ;;
	*)
		if ! git_update "${REPO}" "${PROFILE_REPO}"; then
			echo "==> ${REPO}: Update failed" >&2
			exit 1
		fi
		exec "${PROFILE_REPO}/install.sh" "$@"
		;;
	esac
	;;
esac

${D} ensure_dir ~/.generate-tagsd
${D} ensure_dir ~/.screen
${D} ensure_dir ~/.ssh
${D} ensure_dir ~/.claude
${D} ensure_dir ~/.claude/agents
${D} ensure_dir ~/.claude/skills
${D} ensure_dir ~/.vimundo
${D} ensure_dir ~/bin

${D} link_dir dot.vim
${D} chmod 0700 ~/.viminfo > /dev/null 2>&1
if python3 -m venv --help >/dev/null 2>&1; then
	setup_venv dot.vim/python-venv
fi
${D} link_dir dot.zsh

if [ -z "${D}" ]; then
	if [ -f ~/.ssh/authorized_keys ] && ! [ -d /usr/local/share/system ]; then
		# Don't overwrite it, just ensure all keys are added, and alert
		# on unknown keys
		if tmpd=$(mktemp -d "${TMPDIR:-/tmp}/install.sh.XXXXXXXX"); then
			installed_keys="${tmpd:?}/installed"
			wanted_keys="${tmpd:?}/wanted"
			unknown_keys="${tmpd:?}/unknown"
			sort -u ~/.ssh/authorized_keys | grep -Ev '(^$|^#)' > "${installed_keys}"
			sort -u "${PROFILE_REPO:?}/dot.ssh/authorized_keys" | grep -Ev '(^$|^#)' > "${wanted_keys}"
			comm -2 -3 "${installed_keys}" "${wanted_keys}" > "${unknown_keys:?}"
			if [ -s "${unknown_keys:?}" ]; then
				echo "### Unknown SSH Keys" >&2
				cat "${unknown_keys:?}" >&2
			fi
			# Add missing keys
			comm -1 -3 "${installed_keys}" "${wanted_keys}" >> ~/.ssh/authorized_keys
			rm -rf "${tmpd:?}"
		else
			echo "install.sh: authorized_keys sync: mktemp failed, skipping it" >&2
		fi
		chmod 0600 ~/.ssh/authorized_keys
	elif ! [ -f ~/.ssh/authorized_keys ]; then
		install -v -m 0600 "${PROFILE_REPO}/dot.ssh/authorized_keys" ~/.ssh/authorized_keys
	fi
fi

for f in alert-on-exit benv.sh generate-tags generate-tagsd \
    screen-wrapper.sh ssh-wrapper.sh fixscreen make start-screen tf update-profile \
    fping-wait.sh \
    gen-ssh k \
    lscolors lscolors 24-bit-color.sh; do
	if [ -L ~/bin/"${f}" ]; then
		${D} rm -f ~/bin/"${f:?}"
	fi
done
if [ -L ~/.supp ]; then
	${D} rm -f ~/.supp
fi

# Profile files
${D} link_file dot.bash_logout
${D} link_file dot.bash_profile
${D} link_file dot.bashrc
${D} link_file dot.env.common
${D} copy_file dot.login_conf .login_conf # FreeBSD requires not a symlink
${D} link_file dot.logout.common
${D} link_file dot.profile.common
${D} link_file dot.rc.common
${D} link_file dot.zlogout
${D} link_file dot.zprofile
${D} link_file dot.zshenv
${D} link_file dot.zshrc
# Misc
${D} link_file dot.ctags
${D} link_file dot.git-prompt.conf
${D} link_file dot.gitconfig
${D} link_file dot.gitignore
${D} link_file dot.inputrc
${D} link_file dot.lessfilter
${D} link_file dot.nanorc
${D} link_file dot.screenrc
${D} link_file dot.shellcheckrc
${D} link_file dot.tmux.conf
${D} link_file dot.valgrindrc
${D} link_file dot.vimrc
${D} sync_dir dot.config .config
${D} install_claude_skills
${D} herdr_reload_config
${D} install_herdr_plugins
${D} mkdir -p ~/.dolt
${D} link_file dot.dolt/config_global.json .dolt/config_global.json
${D} mkdir -p ~/.tmux/plugins
${D} link_dir dot.tmux/plugins/tpm
${D} link_dir dot.tmux/plugins/tmux-resurrect
${D} link_dir dot.tmux/plugins/tmux-continuum
${D} link_dir dot.zpool.d

# Process private/local dotfile repos listed in ~/.local.profile-repo
if [ -f ~/.local.profile-repo ]; then
	${D} install -v -m 0700 -d "${PROFILE_REPO}/local.d"
	while read -r _repo_url; do
		case "${_repo_url}" in
		""|\#*) continue ;;
		esac
		_repo_name="${_repo_url##*/}"
		_repo_name="${_repo_name%.git}"
		_repo_dir="${REPO:?}/local.d/${_repo_name}"
		if [ -z "${D}" ]; then
			if [ -d "${_repo_dir}/.git" ]; then
				if ! git_update "${_repo_name:?}" "${_repo_dir:?}"; then
					echo "==> ${_repo_name:?}: Update failed" >&2
					exit 1
				fi
			else
				echo "==> ${_repo_name:?}: Cloning"
				git clone --quiet --depth=1 "${_repo_url}" "${_repo_dir}"
			fi
		fi
		if [ -r "${_repo_dir}/install.sh" ]; then
			echo "==> ${_repo_name:?}: Installing"
			REPO="${_repo_dir}" sh "${_repo_dir}/install.sh" ${D:+-n}
		fi
	done < ~/.local.profile-repo
fi
${D} install_local_gitconfig

if [ -z "${D}" ] && which npm >/dev/null 2>&1; then
	mkdir -p ~/.npm-global
	# npm gets confused if HOME contains symlinks and complains about
	# not being able to change the config.
	npm() {
		local HOME="${HOME}"
		HOME="$(realpath "${HOME}")" || return
		export HOME
		command npm "$@"
	}
	case "$(npm config get prefix)" in
	undefined)
		npm config get prefix
		npm config set prefix ~/.npm-global
		;;
	esac
	npm config set ignore-scripts true
	npm config set min-release-age 2
fi

if command -v zsh >/dev/null 2>&1; then
	${D} zsh -ic 'autoload -Uz compinit; compinit' || :
fi

if command -v tmux >/dev/null 2>&1 && tmux has-session 2>/dev/null; then
	${D} tmux source-file "${HOME}/.tmux.conf"
	${D} tmux display-message ".tmux.conf reloaded"
fi
