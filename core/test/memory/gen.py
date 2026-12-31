# Invented talk as day files: gen.py HOME DAYS LINES_A_DAY [SET]  (ends 2026-12-30). With SET, its talk is mixed into its days.
import random,sys,datetime,os,json
random.seed(7)
home,days,per=sys.argv[1],int(sys.argv[2]),int(sys.argv[3])
syl="ba ke lo mi ra tu ven sor lin dor mas pel gri fen hal jor nik tam vel wes zor bri cla dre".split()
rare=[''.join(random.choice(syl) for _ in range(random.randint(2,3))) for _ in range(30000)]
common="the a I we my is was to for and in on it that with at of have need want make find open check add list time day week home work call send file test code page email shop kitchen garden car train dinner lunch coffee meeting phone door window light water book music game child friend doctor school street house room table price money bill order late early next last new old good bad small big blue green red warm cold".split()
mid="project client invoice printer battery charger mountain river bridge ticket museum concert guitar piano painting ladder hammer drill plumber electrician dentist surgery medicine tablet insurance contract lawyer accountant holiday island beach forest bicycle helmet jacket trousers sweater umbrella suitcase passport airport station platform restaurant bakery butcher pharmacy library cinema theatre football tennis swimming climbing running yoga recipe onion garlic potato carrot tomato pepper cheese butter bread flour sugar salt chicken salmon".split()
vocab=mid+[w for w in common if len(w)>3]+rare[:8000]
random.shuffle(vocab)
stop="the a I we my is was to for and in on it that with at of have".split()
import itertools
W=list(itertools.accumulate(1/(r+10) for r in range(len(vocab))))
def line():
    n=min(90,max(3,int(random.lognormvariate(2.5,.6))))
    return ' '.join(random.choice(stop) if random.random()<.45 else random.choices(vocab,cum_weights=W)[0] for _ in range(n))
mix={}
if len(sys.argv)>4:
    for l in open(sys.argv[4]+'/talk.jsonl'):
        x=json.loads(l); mix.setdefault(x['at'][:10],[]).append((x['at'][11:],x['who'],x['text']))
end=datetime.date(2026,12,30); os.makedirs(home+'/days',exist_ok=True)
for d in range(days):
    day=end-datetime.timedelta(days=days-1-d); E=[]
    for k in range(per):
        m=420+k*900//per; E.append((f"{m//60:02d}:{m%60:02d}",['you','jarvis','you','jarvis','did'][k%5],line()))
    E=sorted(E+mix.get(str(day),[]),key=lambda e:e[0])
    open(f"{home}/days/{day}.md","w").write(f"# {day}\n\n"+''.join(f"{a} {w}: {t}\n" for a,w,t in E))
