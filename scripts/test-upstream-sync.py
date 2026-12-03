"""Offline fixtures for the four isolated tracking transactions."""
import json
from pathlib import Path
import runpy
import tempfile
from urllib.error import HTTPError
from unittest.mock import patch


def self_test():
    api = runpy.run_path(str(Path(__file__).with_name('check-upstream-sync.py')))
    projects, sync, dump, initial = [api[k] for k in ('PROJECTS','sync','dump','initial')]
    old, new, official = '1'*40, '2'*40, '3'*40
    def lookup(path):
        if path.endswith('/releases/latest'):
            return {'tag_name':'v1.0'}
        if '/pulls?' in path:
            return []
        if path.endswith('/branches/update%2Fstable-candidate'):
            return {'commit':{'sha':official}}
        if path.endswith('/commits/v1.0'):
            return {'sha':official}
        if path.endswith(('/commits/main','/commits/master')):
            return {'sha':new}
        assert '/compare/' in path, path
        return dict(status='ahead',files=[dict(filename='src/core.py')],commits=[{'commit':{'message':'new behavior\nprivate details'}}])
    with tempfile.TemporaryDirectory() as tmp:
        d = Path(tmp)
        for k in projects:
            dump(d/'memory'/(k+'.json'),initial(k,old))
        branches = set()
        for k in projects:
            paths = sorted((d/'memory').glob('*.json'))
            before = [p.read_bytes() for p in paths]
            m = sync(d,k,lookup,check_only=True)
            assert before==[p.read_bytes() for p in paths]
            with patch('os.replace',side_effect=OSError('fixture')):
                try:
                    sync(d,k,lookup)
                except OSError:
                    pass
                else:
                    raise AssertionError('write failure was ignored')
            assert before==[p.read_bytes() for p in paths] and paths==sorted((d/'memory').iterdir())
            assert sync(d,k,lookup)==m
            assert [p.stem for i,p in enumerate(paths) if p.read_bytes()!=before[i]]==[k]
            assert json.loads((d/'memory'/(k+'.json')).read_bytes())==m and not sync(d,k,lookup)
            assert (m['oldSha'],m['newSha'],m['release'],m['commits'])==(old,new,'v1.0',['new behavior'])
            assert m['conflictPreflight']=='fast-forward' and m['requiresCloudDeploy']==(k!='magpie-remote')
            assert m['label']==m['branch']=='upstream/'+k and m['titlePrefix']=='[upstream:'+k+']'
            branches.add(m['branch'])
            if k=='t3code':
                assert m['forkHealth']['candidateStatus']=='clean' and m['forkHealth']['forkVsRelease']=='ahead'
        assert len(branches)==4
        def missing(path):
            if '/branches/update%' in path or path.endswith('/releases/latest'):
                raise HTTPError(path,404,'fixture',{},None)
            return lookup(path)
        h = sync(d,'t3code',missing,check_only=True)['forkHealth']
        assert h['candidateStatus']=='absent' and h['forkVsRelease']=='unknown'
        def unavailable(path):
            raise HTTPError(path,503,'fixture',{},None)
        try:
            sync(d,'magpie',unavailable)
        except HTTPError as e:
            assert e.code==503
            e.close()
        else:
            raise AssertionError('API failure ignored')
    print('PASS four isolated PR plans, atomic ledger rollback, no-op/read-only scans, deploy mapping, fork candidate and release health')
