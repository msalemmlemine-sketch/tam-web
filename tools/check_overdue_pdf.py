import subprocess, sys, unicodedata
text=unicodedata.normalize('NFKC',subprocess.check_output(['pdftotext','-layout',sys.argv[1],'-'],text=True))
text=' '.join(''.join(c for c in text if unicodedata.category(c)!='Cf').split())
for phrase in ['المؤسسة','المقاطعة','1100','400','600','500']:
    assert phrase in text, f'Missing PDF content: {phrase}'
print('Grouped overdue PDF verified')
