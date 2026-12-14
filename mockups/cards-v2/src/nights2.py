"""v2 cards for Sam's (friend) nights, and the cover-photo variants of Riley's #1."""
import sys; sys.path.insert(0, "/home/claude/cardwork")
from nights import html_night, NIGHTS
from render2 import render

SAM = {
    1: dict(title="Ade's 30th on the roof", score=9.6, who="Ade, Kemi +4", date="Sat, Nov 14", start="7 PM",
            stops=[("Westlight", ""), ("Lilia", ""), ("Black Flamingo", "")], photos=["rooftop", "candles", "wine"]),
    2: dict(title="Karaoke for Kemi", score=9.2, who="you, Kemi", date="Sat, Dec 5", start="8 PM",
            stops=[("Nom Wah", ""), ("Insa", "")], photos=["karaoke", "neon"]),
    3: dict(title="Rooftop till sunrise", score=8.8, who="you", date="Sun, Dec 6", start="7:40 PM",
            stops=[("Los Tacos No. 1", ""), ("High Line", ""), ("Dante", ""), ("Lucien", "")],
            photos=["highline", "tacos", "dante", "lucien"]),
    4: dict(title="The night Dev learned the tango", score=8.0, who="Kemi", date="Thu, Oct 22", start="9 PM",
            stops=[("Dante", "")], photos=["pisellino"]),
    5: dict(title="Oysters, then a secret disco", score=7.6, who="you, Jess", date="Fri, Sep 25", start="10 PM",
            stops=[("Dante", ""), ("Insa", "")], photos=["neon", "karaoke", "lucien"]),
    6: dict(title="Jazz at midnight, pizza at 3", score=7.1, who="Ade", date="Sun, Aug 9", start="1 PM",
            stops=[("Smalls Jazz Club", "")], photos=["jazz"]),
}
if __name__ == "__main__":
    jobs = [(f"s{r}", html_night(n)) for r, n in SAM.items()] + [(f"s{r}-app", html_night(n, True)) for r, n in SAM.items()]
    render(jobs, "/home/claude/cards-v2/nights2")
