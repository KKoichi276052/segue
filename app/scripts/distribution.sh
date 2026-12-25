# Where the update feed and the DMGs it points to are published; release.sh and
# publish-feed.sh read this. The feed's address is SUFeedURL in app/project.yml, built into
# every copy, so it never changes: kkoichi276052.github.io/segue/appcast.xml.
# (docs/RELEASING.md.)

# This repo's own Pages site serves the feed, from a branch with nothing else on it, and the
# DMGs are the GitHub releases' files.
feed_repo=KKoichi276052/segue
feed_branch=gh-pages
feed_dir=.
# {version} is the release's version.
download_prefix='https://github.com/KKoichi276052/segue/releases/download/v{version}/'
