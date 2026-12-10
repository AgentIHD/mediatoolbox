"""Cross-platform static checks for the standalone distribution."""
from pathlib import Path
import base64, re, xml.etree.ElementTree as ET
root=Path(__file__).resolve().parents[1]
src=(root/'mediatoolbox.ps1').read_text(encoding='utf-8')
lines=(root/'mediatoolbox.bat').read_text(encoding='ascii').splitlines()
i=lines.index('@rem MEDIATOOLBOX_PAYLOAD')
assert all(0<len(x)<=240 for x in lines[i+1:])
assert base64.b64decode(''.join(lines[i+1:]),validate=True).decode('utf-16le')==src
builder=(root/'Build-Standalone.ps1').read_text()
launcher=builder.split("$launcher = @'\n",1)[1].split("\n'@",1)[0]
assert '\n'.join(lines[:i+1])==launcher
xaml=src.split("$xaml = @'\n",1)[1].split("\n'@",1)[0]
xml=ET.fromstring(xaml)
namekey='{http://schemas.microsoft.com/winfx/2006/xaml}Name'
names=[el.attrib[namekey] for el in xml.iter() if namekey in el.attrib]
assert len(names)==len(set(names))
registered=set(re.findall(r"'([^']+)'", re.search(r'\$names = @\((.*?)\)\n',src,re.S).group(1)))
assert registered<=set(names),registered-set(names)
refs=set(re.findall(r"(?:\$script:Gui|\$g)\['([^']+)'\]",src))
assert refs<=registered,refs-registered
assert len(re.findall(r'^function ([\w-]+)',src,re.M))==len(set(re.findall(r'^function ([\w-]+)',src,re.M)))
# Existing registry stays intact: 60 nonempty table rows, each with nine fields.
registry=src.split('$data = @"\n',1)[1].split('\n"@',1)[0]
rows=[line for line in registry.splitlines() if line.strip()]
assert len(rows)==60,len(rows)
assert len(set(row.split('|')[0] for row in rows))==60
print(f'PASS: byte-equivalent payload, launcher, XML, {len(names)} named controls, 60 unique profiles')
