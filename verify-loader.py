from unittest.mock import Mock, patch

import confluent_kafka
import pandas as pd
import pandas_redshift
import pandas_redshift.core as core
import psycopg2
from sqlalchemy import create_engine

from db.loaders.redshift_loader import insert_df
from messages import SessionEnd
from msgcodec import MessageCodec

assert pd.__version__ == '2.2.3'
assert confluent_kafka.libversion()[0].startswith('2.16.')
assert psycopg2.__version__.startswith('2.9.9')
assert create_engine('redshift+psycopg2://fixture:fixture@localhost/fixture').dialect.name == 'redshift'
s3 = Mock()
database = Mock()
cursor = database.cursor.return_value
frame = pd.DataFrame({'event_id': [42], 'name': ['sample']})
with patch.multiple(core, s3=s3, s3_bucket_var='test-bucket', s3_subdirectory_var='stage/',
                    create=True, connect=database, cursor=cursor, aws_1='', aws_2='', aws_role='', aws_token=''):
    insert_df(pandas_redshift, frame, 'connector_events')
upload = s3.Bucket.return_value.put_object.call_args.kwargs
assert upload['Body'] == 'event_id|name\n42|sample\n', upload
sql = cursor.execute.call_args.args[0]
assert 'copy connector_events' in sql.lower(), sql
assert f"from 's3://test-bucket/{upload['Key']}'" in sql, sql
assert "delimiter '|'" in sql, sql
database.commit.assert_called_once_with()
print('Redshift loader produced the expected S3 body and committed one COPY')
