#!/bin/zsh
# Puts the update feed release.sh wrote (app/build/release/appcast.xml) online, at the
# SUFeedURL in app/project.yml, with its DMG when that's served from the same place. Where
# both go is in scripts/distribution.sh. Run it once the GitHub release is published: what's
# in the feed is offered to everyone at their next daily check.
#
#   app/scripts/publish-feed.sh
#   app/scripts/publish-feed.sh --dry-run   lays the files out in a scratch folder instead,
#                                           without checking the release or pushing
set -euo pipefail

dry=0
for arg in "$@"; do
  case $arg in
    --dry-run) dry=1 ;;
    *) print -u2 "Unknown argument: $arg"; exit 2 ;;
  esac
done

app_dir=${0:A:h:h}
cd $app_dir
source $app_dir/scripts/distribution.sh
out=$app_dir/build/release
feed=$out/appcast.xml
step() { print -P "%B==> $*%b" }

[[ -f $feed ]] || { print -u2 "No feed at $feed; run app/scripts/release.sh first."; exit 1; }
# The newest entry, the one this release added, is the one with the highest build number,
# wherever it sits in the file.
items="//*[local-name()='item']"
x() { xmllint --xpath "string($1)" $feed }
build=$(xmllint --xpath "$items/*[local-name()='version']" $feed 2>/dev/null | grep -o '>[0-9]*<' | tr -d '<>' | sort -n | tail -1)
[[ -n $build ]] || { print -u2 "Couldn't read the newest entry in $feed."; exit 1; }
item="${items}[*[local-name()='version']='$build']"
version=$(x "$item/*[local-name()='shortVersionString']")
url=$(x "$item/*[local-name()='enclosure']/@url")
sig=$(x "$item/*[local-name()='enclosure']/@*[local-name()='edSignature']")
[[ -n $version && -n $url && -n $sig ]] || { print -u2 "Couldn't read the newest entry (build $build) in $feed."; exit 1; }
dmg=$out/${url:t}
sparkle_bin=$app_dir/build/ReleaseData/SourcePackages/artifacts/sparkle/Sparkle/bin
prefix=${download_prefix//\{version\}/$version}
feed_url=$(/usr/libexec/PlistBuddy -c 'Print :SUFeedURL' $app_dir/Segue/Info.plist)

if (( ! dry )); then
  step "Checking v$version is published"
  draft=$(gh release view v$version --json isDraft -q .isDraft)
  [[ $draft == false ]] || { print -u2 "v$version is still a draft. Review and publish it on GitHub first."; exit 1; }
fi
# The DMG that goes out is the one reviewed and published, and the one the feed's signature is
# for: a release.sh run after publishing (a test build, say) overwrites both in build/release/.
if [[ -f $dmg ]]; then
  step "Checking ${dmg:t} against the feed$( (( dry )) || print ' and the release')"
  $sparkle_bin/sign_update --account ${SEGUE_SPARKLE_ACCOUNT:-segue} --verify $dmg $sig >/dev/null ||
    { print -u2 "${dmg:t} doesn't match the feed's signature for build $build."; exit 1; }
  if (( ! dry )); then
    published=$(gh release download v$version --pattern "${dmg:t}.sha256" --output - | awk '{print $1}')
    local_sum=$(shasum -a 256 $dmg | awk '{print $1}')
    [[ -n $published && $published == $local_sum ]] ||
      { print -u2 "${dmg:t} here isn't the DMG attached to the published v$version. Download that one, or make a new release."; exit 1; }
  fi
fi
# A DMG served elsewhere (a GitHub release) must download without signing in, as Sparkle does.
hosted=0
[[ $url == ${prefix}* && $prefix == ${feed_url:h}/* ]] && hosted=1
if (( ! hosted )); then
  (( dry )) ||
  curl -fsIL -o /dev/null $url || { print -u2 "$url can't be downloaded without signing in."; exit 1; }
else
  [[ -f $dmg ]] || { print -u2 "No $dmg to publish with the feed."; exit 1; }
fi

step "Pushing to $feed_repo ($feed_branch)"
work=$(mktemp -d)
(( dry )) || trap 'rm -rf $work' EXIT
if (( dry )); then
  git -C $work init --quiet
elif git ls-remote --exit-code --heads https://github.com/$feed_repo.git $feed_branch >/dev/null 2>&1; then
  gh repo clone $feed_repo $work -- --quiet --depth 1 --branch $feed_branch
else
  # The first feed: a branch with nothing else on it.
  gh repo clone $feed_repo $work -- --quiet --depth 1
  git -C $work checkout --quiet --orphan $feed_branch
  git -C $work rm -rf --quiet --ignore-unmatch .
fi
# Served as is, without Jekyll.
touch $work/.nojekyll
dir=$work/$feed_dir
mkdir -p $dir
cp $feed $dir/appcast.xml
if (( hosted )); then
  # The DMG's place under the feed's folder, from its URL.
  rel=${url#${feed_url:h}/}
  [[ $rel == */* ]] && sub=${rel:h} || sub=.
  mkdir -p $dir/$sub
  cp $dmg $dir/$sub/
fi
git -C $work add -A
if ! git -C $work diff --cached --quiet; then
  # As this checkout's author: the fresh clone would use the Mac's global email, which may be private.
  git -C $work -c user.name="$(git config user.name)" -c user.email="$(git config user.email)" \
    commit --quiet -m "Segue $version"
fi
if (( dry )); then
  print "Dry run: what would be pushed is in $work:"
  (cd $work && git ls-files)
  exit 0
fi
git -C $work push --quiet origin $feed_branch
# Pages serves the branch's root; turned on here the first time. GitHub may turn it on by itself
# when the branch is pushed, after the first call and before the second, which then gets a 409.
if ! gh api repos/$feed_repo/pages >/dev/null 2>&1; then
  if err=$(gh api -X POST repos/$feed_repo/pages -f "source[branch]=$feed_branch" -f "source[path]=/" 2>&1 >/dev/null); then
    print "Turned on GitHub Pages for $feed_repo ($feed_branch)."
  elif [[ $err != *"(HTTP 409)"* ]]; then
    print -u2 "Pushed the feed, but couldn't turn on GitHub Pages for $feed_repo: $err"
    exit 1
  fi
fi
print "Pushed. GitHub Pages serves it in a minute or so; check with:"
print "  curl -s $feed_url | grep shortVersionString"
print "  curl -sIL $url | grep -i '^HTTP\\|^content-length'"
