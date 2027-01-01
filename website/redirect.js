// Carry the original fragment (e.g. #ask) through the move to one page.
location.replace('/' + location.search + (location.hash || document.querySelector('a').hash))
